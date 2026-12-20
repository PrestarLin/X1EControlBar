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
        check(!d.showCurrent, "default current off")
        check(!d.isEmpty, "default not empty")
        check(d.summary == "电量 · 功率 · 温度 · 风扇", "summary default -> \(d.summary)")

        let none = StatusBarDisplayOptions(showBattery: false, showCpuPower: false,
                                           showTemperature: false, showFan: false, showCurrent: false)
        check(none.isEmpty, "all off isEmpty")
        check(none.summary == "仅图标", "all off summary -> \(none.summary)")

        var only = StatusBarDisplayOptions(showBattery: false, showCpuPower: false,
                                           showTemperature: false, showFan: false, showCurrent: true)
        check(!only.isEmpty && only.summary == "电流", "only current -> \(only.summary)")
        only.showBattery = true
        check(only.summary == "电量 · 电流", "battery+current -> \(only.summary)")

        if failures > 0 { print("FAILED \(failures)"); exit(1) }
        print("OK")
    }
}
