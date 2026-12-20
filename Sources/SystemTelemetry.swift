import Foundation

// MARK: - 系统遥测数据结构（融合自 X1EStatus SystemMetrics）

/// 处理器 / 内存 / 网速 / GPU / 显示·存储 / 运行时长的一体化快照。
/// 所有字段带默认值；数据源缺席时对应 `*Valid` 为 false，UI 显示「不可用」。
struct SystemTelemetry {
    // 处理器忙率
    var cpuTotalPct: Double = 0
    var cpuUserPct: Double = 0
    var cpuSysPct: Double = 0
    var cpuValid: Bool = false

    // 内存
    var memTotalBytes: UInt64 = 0
    var memUsedBytes: UInt64 = 0
    var memAppBytes: UInt64 = 0
    var memWiredBytes: UInt64 = 0
    var memCompressedBytes: UInt64 = 0
    var memAvailBytes: UInt64 = 0
    var memUsedPct: Double = 0
    var swapUsedBytes: UInt64 = 0
    var swapTotalBytes: UInt64 = 0
    var pressureLevel: Int = 1
    var memValid: Bool = false

    // 网络
    var rxBps: UInt64 = 0
    var txBps: UInt64 = 0
    var sessionRxBytes: UInt64 = 0
    var sessionTxBytes: UInt64 = 0
    var primaryInterface: String = ""
    var primaryKind: String = ""
    var primaryIpv4: String = ""
    var netActive: Bool = false
    var netValid: Bool = false

    // GPU
    var gpuFreqMhz: UInt32 = 0
    var gpuMaxMhz: UInt32 = 0
    var gpuCeilingMhz: UInt32 = 0
    var gpuBusyPct: UInt32 = 0
    var gpuValid: Bool = false

    // 显示 / 背光
    var displayW: UInt32 = 0
    var displayH: UInt32 = 0
    var displayHz: UInt32 = 0
    var displayValid: Bool = false
    var backlightPct: Int = 0
    var backlightValid: Bool = false

    // 存储
    var storageTotalBytes: UInt64 = 0
    var storageUsedBytes: UInt64 = 0
    var storageAvailBytes: UInt64 = 0
    var storageValid: Bool = false

    // 运行时长 / 负载 / 内核
    var uptimeSeconds: UInt64 = 0
    var uptimeValid: Bool = false
    var kernelRelease: String = ""
    var load1: Double = 0
    var load5: Double = 0
    var load15: Double = 0
    var loadValid: Bool = false

    init() {}
}

// MARK: - 格式化工具（纯函数，可主机单测）

enum X1EFormat {
    /// 网络速率：1000 进制（B/s, KB/s, MB/s, GB/s），保留 1 位小数。
    static func rate(_ bytesPerSec: UInt64) -> String {
        let v = Double(bytesPerSec)
        if v < 1000 { return "\(bytesPerSec) B/s" }
        let units = ["KB/s", "MB/s", "GB/s", "TB/s"]
        var value = v / 1000.0
        var idx = 0
        while value >= 1000 && idx < units.count - 1 {
            value /= 1000.0
            idx += 1
        }
        return String(format: "%.1f %@", value, units[idx])
    }

    /// 容量：1024 进制（显示 B/KB/MB/GB/TB），保留 1 位小数。
    static func bytesCompact(_ bytes: UInt64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let units = ["KB", "MB", "GB", "TB", "PB"]
        var value = Double(bytes) / 1024.0
        var idx = 0
        while value >= 1024 && idx < units.count - 1 {
            value /= 1024.0
            idx += 1
        }
        return String(format: "%.1f %@", value, units[idx])
    }

    /// 运行时长：天 / 小时 / 分钟。
    static func uptime(_ seconds: UInt64) -> String {
        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        let mins = (seconds % 3600) / 60
        var parts: [String] = []
        if days > 0 { parts.append("\(days) 天") }
        if hours > 0 { parts.append("\(hours) 小时") }
        if mins > 0 || parts.isEmpty { parts.append("\(mins) 分钟") }
        return parts.joined(separator: " ")
    }

    /// 百分比钳制到 [0, 100]。
    static func clampPct(_ v: Double) -> Double {
        if v.isNaN { return 0 }
        return max(0, min(100, v))
    }
}

// MARK: - 网络速率计算（纯函数，可主机单测）

enum X1ENetRate {
    /// 由累计字节差与时间差计算瞬时速率（B/s）。回绕或非法输入返回 0。
    static func compute(prevCum: UInt64, curCum: UInt64, dtSec: Double) -> UInt64 {
        guard dtSec > 0, curCum >= prevCum else { return 0 }
        let delta = Double(curCum - prevCum)
        let rate = delta / dtSec
        if rate <= 0 || rate.isNaN || rate.isInfinite { return 0 }
        return UInt64(rate.rounded())
    }
}
