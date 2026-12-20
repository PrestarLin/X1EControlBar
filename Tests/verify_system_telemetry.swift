import Foundation

@main
struct SystemTelemetryTests {
    static var failures = 0

    static func check(_ cond: Bool, _ name: String) {
        if cond { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
    }

    static func main() {
        check(X1EFormat.rate(0) == "0 B/s", "rate(0)")
        check(X1EFormat.rate(1024) == "1.0 KB/s", "rate(1024) -> \(X1EFormat.rate(1024))")
        check(X1EFormat.rate(1_258_291) == "1.3 MB/s", "rate(1258291) -> \(X1EFormat.rate(1_258_291))")

        check(X1EFormat.bytesCompact(0) == "0 B", "bytesCompact(0)")
        check(X1EFormat.bytesCompact(1024) == "1.0 KB", "bytesCompact(1024) -> \(X1EFormat.bytesCompact(1024))")
        check(X1EFormat.bytesCompact(3_650_000_000) == "3.4 GB", "bytesCompact(3.65e9) -> \(X1EFormat.bytesCompact(3_650_000_000))")

        check(X1EFormat.uptime(0) == "0 分钟", "uptime(0) -> \(X1EFormat.uptime(0))")
        let u = X1EFormat.uptime(90_061)
        check(u.contains("1 天") && u.contains("1 小时"), "uptime(90061) -> \(u)")

        check(X1EFormat.clampPct(-5) == 0, "clampPct(-5)")
        check(X1EFormat.clampPct(120) == 100, "clampPct(120)")
        check(X1EFormat.clampPct(42.5) == 42.5, "clampPct(42.5)")

        check(X1ENetRate.compute(prevCum: 0, curCum: 2048, dtSec: 2.0) == 1024, "netrate normal")
        check(X1ENetRate.compute(prevCum: 100, curCum: 50, dtSec: 1.0) == 0, "netrate wrap -> 0")
        check(X1ENetRate.compute(prevCum: 0, curCum: 100, dtSec: 0) == 0, "netrate dt0 -> 0")

        if failures > 0 { print("FAILED \(failures)"); exit(1) }
        print("OK")
    }
}
