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
        check(d.showPlugIcon, "default plug icon on")
        check(!d.isTextEmpty, "default text not empty")
        check(d.summary == "图标 · 电量 · 功率 · 温度 · 风扇", "summary default -> \(d.summary)")

        let none = StatusBarDisplayOptions(showBattery: false, showCpuPower: false,
                                           showTemperature: false, showFan: false, showCurrent: false,
                                           showPlugIcon: false)
        check(none.isTextEmpty, "all text off isTextEmpty")
        check(none.summary == "仅图标", "all off summary -> \(none.summary)")

        // 只关图标，保留文字：图标隐藏但文字仍在
        let noIcon = StatusBarDisplayOptions(showBattery: true, showCpuPower: false,
                                             showTemperature: false, showFan: false, showCurrent: false,
                                             showPlugIcon: false)
        check(!noIcon.isTextEmpty, "no icon but battery -> text not empty")
        check(noIcon.summary == "电量", "no icon summary -> \(noIcon.summary)")

        // 只关文字，保留图标：只剩图标
        let onlyIcon = StatusBarDisplayOptions(showBattery: false, showCpuPower: false,
                                               showTemperature: false, showFan: false, showCurrent: false,
                                               showPlugIcon: true)
        check(onlyIcon.isTextEmpty, "only icon: text empty")
        check(onlyIcon.summary == "图标", "only icon summary -> \(onlyIcon.summary)")

        var only = StatusBarDisplayOptions(showBattery: false, showCpuPower: false,
                                           showTemperature: false, showFan: false, showCurrent: true,
                                           showPlugIcon: false)
        check(!only.isTextEmpty && only.summary == "电流", "only current -> \(only.summary)")
        only.showBattery = true
        check(only.summary == "电量 · 电流", "battery+current -> \(only.summary)")

        if failures > 0 { print("FAILED \(failures)"); exit(1) }
        print("OK")
    }
}
