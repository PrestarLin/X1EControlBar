import Foundation

@main
struct DisplayOptionsTests {
    static var failures = 0
    static func check(_ c: Bool, _ n: String) {
        if c { print("PASS \(n)") } else { print("FAIL \(n)"); failures += 1 }
    }
    static func main() {
        let d = StatusBarDisplayOptions.default
        check(d.showBattery && d.showCpuPower && d.showTemperature && d.showFan, "default four on")
        check(!d.showCurrent && !d.showNet && !d.showCpuUsage && !d.showMemory && !d.showGpu, "default optional off")
        check(d.showPlugIcon, "default plug icon on")
        check(!d.isTextEmpty, "default text not empty")
        check(!d.needsSystemSample, "default needs no system sample")
        check(d.summary == "图标 · 电量 · 功率 · 温度 · 风扇", "summary default -> \(d.summary)")

        // 任一系统项开启 -> needsSystemSample
        var s = StatusBarDisplayOptions.default
        s.showNet = true
        check(s.needsSystemSample, "net -> needsSystemSample")
        check(s.summary.hasSuffix("网速"), "summary ends 网速 -> \(s.summary)")
        s.showNet = false
        s.showCpuUsage = true
        check(s.needsSystemSample, "cpuUsage -> needsSystemSample")
        s.showCpuUsage = false
        s.showMemory = true
        check(s.needsSystemSample, "memory -> needsSystemSample")
        s.showMemory = false
        s.showGpu = true
        check(s.needsSystemSample, "gpu -> needsSystemSample")

        // 全关
        let none = StatusBarDisplayOptions(showBattery: false, showCpuPower: false, showCpuUsage: false,
                                           showMemory: false, showGpu: false, showTemperature: false,
                                           showFan: false, showCurrent: false, showNet: false,
                                           showPlugIcon: false)
        check(none.isTextEmpty, "all text off isTextEmpty")
        check(!none.needsSystemSample, "all off needs no sample")
        check(none.summary == "仅图标", "all off summary -> \(none.summary)")

        // 只关图标，保留文字
        let noIcon = StatusBarDisplayOptions(showBattery: true, showCpuPower: false, showCpuUsage: false,
                                             showMemory: false, showGpu: false, showTemperature: false,
                                             showFan: false, showCurrent: false, showNet: false,
                                             showPlugIcon: false)
        check(!noIcon.isTextEmpty, "no icon but battery -> text not empty")
        check(noIcon.summary == "电量", "no icon summary -> \(noIcon.summary)")

        // 只留图标
        let onlyIcon = StatusBarDisplayOptions(showBattery: false, showCpuPower: false, showCpuUsage: false,
                                               showMemory: false, showGpu: false, showTemperature: false,
                                               showFan: false, showCurrent: false, showNet: false,
                                               showPlugIcon: true)
        check(onlyIcon.isTextEmpty, "only icon: text empty")
        check(onlyIcon.summary == "图标", "only icon summary -> \(onlyIcon.summary)")

        // 顺序：电量 功率 CPU 内存 GPU 温度 风扇 电流 网速
        var full = StatusBarDisplayOptions.default
        full.showCpuUsage = true; full.showMemory = true; full.showGpu = true
        full.showCurrent = true; full.showNet = true
        check(full.summary == "图标 · 电量 · 功率 · CPU · 内存 · GPU · 温度 · 风扇 · 电流 · 网速",
              "full order -> \(full.summary)")

        if failures > 0 { print("FAILED \(failures)"); exit(1) }
        print("OK")
    }
}
