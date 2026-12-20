import Darwin
import Foundation
import IOKit
import CoreGraphics

/// 原生系统遥测采集器（融合自 X1EStatus SystemMetrics.m）。
/// 一次 `sample(full:)` 读取处理器忙率、内存、网速、GPU、显示/背光、存储、运行时长。
/// 所有数据源缺席时只把对应 `*Valid` 置 false，不崩溃、不填假值。
final class SystemSampler {
    // 处理器忙率上次采样
    private var prevUser: UInt64 = 0
    private var prevNice: UInt64 = 0
    private var prevSys: UInt64 = 0
    private var prevIdle: UInt64 = 0
    private var havePrevCpu = false

    // 网络累计
    private var prevIfBytes: [String: (rx: UInt64, tx: UInt64)] = [:]
    private var cumulativeRx: UInt64 = 0
    private var cumulativeTx: UInt64 = 0
    private var prevNetUptimeNs: UInt64 = 0
    private var haveNetSample = false

    private let pageSize: UInt64
    private let totalMemBytes: UInt64

    private var gpuService: io_service_t = 0
    private var backlightService: io_service_t = 0

    init() {
        var ps: vm_size_t = 0
        pageSize = host_page_size(mach_host_self(), &ps) == KERN_SUCCESS ? UInt64(ps) : 4096
        var mem: UInt64 = 0
        var sz = MemoryLayout<UInt64>.size
        if sysctlbyname("hw.memsize", &mem, &sz, nil, 0) == 0, mem > 0 {
            totalMemBytes = mem
        } else {
            totalMemBytes = 32 * 1024 * 1024 * 1024
        }
    }

    // MARK: - 采样入口

    func sample(full: Bool) -> SystemTelemetry {
        var t = SystemTelemetry()
        sampleCPU(&t)
        sampleMemory(&t)
        sampleNetwork(&t)
        if full {
            sampleGPU(&t)
            sampleDisplay(&t)
            sampleStorage(&t)
            sampleUptime(&t)
        }
        return t
    }

    // MARK: - 处理器忙率

    private func sampleCPU(_ t: inout SystemTelemetry) {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                     &cpuCount, &info, &infoCount)
        guard kr == KERN_SUCCESS, let info, cpuCount > 0 else { return }
        var user: UInt64 = 0, nice: UInt64 = 0, sys: UInt64 = 0, idle: UInt64 = 0
        let stride = Int(CPU_STATE_MAX)
        for i in 0..<Int(cpuCount) {
            let base = i * stride
            user += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            nice += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            sys  += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            idle += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
        }
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                      vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size))

        if havePrevCpu {
            let dUser = (user &- prevUser) &+ (nice &- prevNice)
            let dSys = sys &- prevSys
            let dIdle = idle &- prevIdle
            let dTot = dUser &+ dSys &+ dIdle
            if dTot > 0 {
                t.cpuUserPct = 100.0 * Double(dUser) / Double(dTot)
                t.cpuSysPct = 100.0 * Double(dSys) / Double(dTot)
                t.cpuTotalPct = t.cpuUserPct + t.cpuSysPct
                t.cpuValid = true
            }
        }
        prevUser = user; prevNice = nice; prevSys = sys; prevIdle = idle
        havePrevCpu = true
    }

    // MARK: - 内存

    private func sampleMemory(_ t: inout SystemTelemetry) {
        t.memTotalBytes = totalMemBytes
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { ip in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, ip, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }
        let app = vm.internal_page_count > vm.purgeable_count
            ? UInt64(vm.internal_page_count - vm.purgeable_count) : 0
        let wired = UInt64(vm.wire_count)
        let comp = UInt64(vm.compressor_page_count)
        t.memAppBytes = app * pageSize
        t.memWiredBytes = wired * pageSize
        t.memCompressedBytes = comp * pageSize
        t.memUsedBytes = (app + wired + comp) * pageSize
        t.memAvailBytes = t.memTotalBytes > t.memUsedBytes ? t.memTotalBytes - t.memUsedBytes : 0
        if t.memTotalBytes > 0 {
            t.memUsedPct = X1EFormat.clampPct(100.0 * Double(t.memUsedBytes) / Double(t.memTotalBytes))
        }
        var xsw = xsw_usage()
        var xsz = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &xsw, &xsz, nil, 0) == 0 {
            t.swapUsedBytes = xsw.xsu_used
            t.swapTotalBytes = xsw.xsu_total
        }
        var pressure: Int32 = 0
        var psz = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &psz, nil, 0) == 0 {
            t.pressureLevel = Int(pressure)
        }
        t.memValid = true
    }

    // MARK: - 网络速率

    private func sampleNetwork(_ t: inout SystemTelemetry) {
        let nowNs = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var needed = 0
        guard sysctl(&mib, 6, nil, &needed, nil, 0) == 0, needed > 0 else {
            t.netValid = haveNetSample
            t.rxBps = 0; t.txBps = 0
            return
        }
        var buf = [UInt8](repeating: 0, count: needed)
        var len = needed
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else {
            t.netValid = haveNetSample
            return
        }

        var curIfs: [String: (rx: UInt64, tx: UInt64)] = [:]
        var tickRx: UInt64 = 0
        var tickTx: UInt64 = 0
        var bestName = ""
        var bestKind = ""
        var bestRank = 0
        var bestDelta: UInt64 = 0

        var offset = 0
        let hdrSize = MemoryLayout<if_msghdr2>.size
        while offset + 4 <= len {
            let msglen = Int(buf[offset]) | (Int(buf[offset + 1]) << 8)
            let type = buf[offset + 3]
            if msglen < 4 || offset + msglen > len { break }
            if type == UInt8(RTM_IFINFO2) && msglen >= hdrSize {
                let ifm2 = buf.withUnsafeBytes { raw -> if_msghdr2 in
                    raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                }
                let flags = Int32(ifm2.ifm_flags)
                let reqFlags = IFF_UP | IFF_RUNNING
                if (flags & reqFlags) == reqFlags && (flags & IFF_LOOPBACK) == 0 {
                    if let name = extractIfName(buf: buf, offset: offset, msglen: msglen, hdrSize: hdrSize),
                       isCountedInterface(name) {
                        let ib = ifm2.ifm_data.ifi_ibytes
                        let ob = ifm2.ifm_data.ifi_obytes
                        var ifDelta: UInt64 = 0
                        if haveNetSample, let prev = prevIfBytes[name] {
                            let dRx = ib >= prev.rx ? ib - prev.rx : 0
                            let dTx = ob >= prev.tx ? ob - prev.tx : 0
                            tickRx &+= dRx
                            tickTx &+= dTx
                            ifDelta = dRx &+ dTx
                        }
                        curIfs[name] = (ib, ob)
                        let kind = classifyInterface(name)
                        var rank = 1
                        if ifDelta > 0 { rank = 4 }
                        else if ib > 0 { rank = (kind == "Wi-Fi") ? 3 : 2 }
                        if rank > bestRank || (rank == bestRank && ifDelta > bestDelta) {
                            bestRank = rank
                            bestDelta = ifDelta
                            bestKind = kind
                            bestName = name
                        }
                    }
                }
            }
            offset += msglen
        }

        let prevRx = cumulativeRx
        let prevTx = cumulativeTx
        cumulativeRx &+= tickRx
        cumulativeTx &+= tickTx

        let dt = (haveNetSample && nowNs > prevNetUptimeNs)
            ? Double(nowNs - prevNetUptimeNs) / 1e9 : 0
        t.rxBps = X1ENetRate.compute(prevCum: prevRx, curCum: cumulativeRx, dtSec: dt)
        t.txBps = X1ENetRate.compute(prevCum: prevTx, curCum: cumulativeTx, dtSec: dt)
        t.sessionRxBytes = cumulativeRx
        t.sessionTxBytes = cumulativeTx
        t.netActive = !curIfs.isEmpty
        t.primaryInterface = bestName
        t.primaryKind = bestKind
        t.primaryIpv4 = primaryIPv4(matching: bestName)
        t.netValid = true

        prevIfBytes = curIfs
        prevNetUptimeNs = nowNs
        haveNetSample = true
    }

    private func extractIfName(buf: [UInt8], offset: Int, msglen: Int, hdrSize: Int) -> String? {
        // struct sockaddr_dl 紧跟 if_msghdr2：sdl_len(0) sdl_family(1) sdl_index(2..3)
        // sdl_type(4) sdl_nlen(5) sdl_alen(6) sdl_slen(7) sdl_data(8..)
        let sdlStart = offset + hdrSize
        guard sdlStart + 8 <= offset + msglen else { return nil }
        let family = buf[sdlStart + 1]
        let nlen = Int(buf[sdlStart + 5])
        guard family == UInt8(AF_LINK), nlen > 0 else { return nil }
        let dataStart = sdlStart + 8
        guard dataStart + nlen <= offset + msglen else { return nil }
        let bytes = buf[dataStart..<(dataStart + nlen)]
        return String(bytes: bytes, encoding: .utf8)
    }

    private func isCountedInterface(_ name: String) -> Bool {
        if name.isEmpty { return false }
        let excluded = ["lo", "bridge", "utun", "awdl", "llw", "gif", "stf", "ap",
                        "anpi", "pktap", "ipsec", "XHC"]
        for p in excluded where name.hasPrefix(p) { return false }
        return true
    }

    private func classifyInterface(_ name: String) -> String {
        if name == "en0" || name == "en1" { return "Wi-Fi" }
        if name.hasPrefix("pdp_ip") { return "蜂窝" }
        return "以太网"
    }

    private func primaryIPv4(matching ifName: String) -> String {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return "" }
        defer { freeifaddrs(ifap) }
        var result = ""
        var foundPrimary = false
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            guard let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(cur.pointee.ifa_flags)
            guard (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING),
                  (flags & IFF_LOOPBACK) == 0 else { continue }
            let name = String(cString: cur.pointee.ifa_name)
            guard isCountedInterface(name) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if name == ifName { foundPrimary = true; result = ip }
                else if !foundPrimary && result.isEmpty { result = ip }
            }
        }
        return result
    }

    // MARK: - GPU

    private func sampleGPU(_ t: inout SystemTelemetry) {
        if gpuService == 0 {
            gpuService = IOServiceGetMatchingService(kIOMainPortDefault,
                                                    IOServiceMatching("NativeAdrenoGpuPublished"))
        }
        guard gpuService != 0 else { return }
        if let freq = regInt64(gpuService, "X1EGpuFreqMHz"), freq > 0 {
            t.gpuFreqMhz = UInt32(freq)
            t.gpuValid = true
        }
        if let busy = regInt64(gpuService, "X1EGpuDcvsBusyPct"), busy >= 0, busy <= 100 {
            t.gpuBusyPct = UInt32(busy)
        }
        t.gpuMaxMhz = gpuOppMhz(11)
        t.gpuCeilingMhz = t.gpuMaxMhz
        if let fuse = readSysctlString("debug.x1e_gpu_fuse_info") {
            if let effMax = parseField(fuse, "effMax="), effMax > 0 {
                let mhz = gpuOppMhz(UInt32(effMax))
                if mhz > 0 { t.gpuMaxMhz = mhz; t.gpuCeilingMhz = mhz; t.gpuValid = true }
            }
            if let cap = parseField(fuse, "tmCap="), cap > 0 {
                let capMhz = gpuOppMhz(UInt32(cap))
                if capMhz > 0 && capMhz < t.gpuMaxMhz { t.gpuCeilingMhz = capMhz }
            }
        }
    }

    private func gpuOppMhz(_ idx: UInt32) -> UInt32 {
        let table: [UInt32] = [0, 300, 390, 550, 687, 744, 800, 925, 1000, 1100, 1175, 1250, 1375, 1500]
        return Int(idx) < table.count ? table[Int(idx)] : 0
    }

    // MARK: - 显示 / 背光

    private func sampleDisplay(_ t: inout SystemTelemetry) {
        if let mode = CGDisplayCopyDisplayMode(CGMainDisplayID()) {
            let pw = mode.pixelWidth
            let ph = mode.pixelHeight
            let hz = mode.refreshRate
            if pw > 0 && ph > 0 {
                t.displayW = UInt32(pw)
                t.displayH = UInt32(ph)
                t.displayHz = hz > 1.0 ? UInt32(hz.rounded()) : 0
                t.displayValid = true
            }
        }
        if backlightService == 0 {
            backlightService = IOServiceGetMatchingService(kIOMainPortDefault,
                                                          IOServiceMatching("X1EBacklight"))
        }
        if backlightService != 0,
           let params = IORegistryEntryCreateCFProperty(backlightService, "IODisplayParameters" as CFString,
                                                        kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
           let brightness = params["brightness"] as? [String: Any],
           let value = (brightness["value"] as? NSNumber)?.doubleValue,
           let maxV = (brightness["max"] as? NSNumber)?.doubleValue, maxV > 0 {
            t.backlightPct = max(0, min(100, Int((100.0 * value / maxV).rounded())))
            t.backlightValid = true
        }
    }

    // MARK: - 存储

    private func sampleStorage(_ t: inout SystemTelemetry) {
        var fs = statfs()
        let path: String
        if statfs("/System/Volumes/Data", &fs) == 0 {
            path = "/System/Volumes/Data"
        } else if statfs("/", &fs) == 0 {
            path = "/"
        } else {
            return
        }
        _ = path
        let bsize = UInt64(fs.f_bsize)
        let total = UInt64(fs.f_blocks) * bsize
        let avail = UInt64(fs.f_bavail) * bsize
        guard total > 0 else { return }
        t.storageTotalBytes = total
        t.storageAvailBytes = avail
        t.storageUsedBytes = total > avail ? total - avail : 0
        t.storageValid = true
    }

    // MARK: - 运行时长 / 负载 / 内核

    private func sampleUptime(_ t: inout SystemTelemetry) {
        var bt = timeval()
        var bsz = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &bt, &bsz, nil, 0) == 0, bt.tv_sec > 0 {
            let now = time(nil)
            if now > bt.tv_sec {
                t.uptimeSeconds = UInt64(now - bt.tv_sec)
                t.uptimeValid = true
            }
        }
        t.kernelRelease = readSysctlString("kern.osrelease") ?? ""
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) >= 3 {
            t.load1 = loads[0]; t.load5 = loads[1]; t.load15 = loads[2]
            t.loadValid = true
        }
    }

    // MARK: - 底层工具

    private func regInt64(_ svc: io_service_t, _ key: String) -> Int64? {
        guard let ref = IORegistryEntryCreateCFProperty(svc, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        let val = ref.takeRetainedValue()
        if let n = val as? NSNumber { return n.int64Value }
        return nil
    }

    private func readSysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size + 1)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    private func parseField(_ s: String, _ key: String) -> UInt32? {
        guard let r = s.range(of: key) else { return nil }
        let rest = s[r.upperBound...]
        let digits = rest.prefix { $0.isNumber || $0 == "-" }
        return UInt32(digits)
    }
}
