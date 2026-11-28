import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only Protection scan of the real Mac for timing (budget ≤ 3 s). Opt-in:
/// `HK_REAL_SCAN=1 swift test --filter ProtectionRealMac`. Prints counts only, never names.
@Suite("ProtectionRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct ProtectionRealMacTests {
    @Test func protectionScanTiming() async {
        let clock = ContinuousClock()
        var report: ProtectionReport?
        let elapsed = await clock.measure {
            report = await ProtectionScanner(roots: .system, runner: ProcessCommandRunner()).scan()
        }
        guard let report else { return }
        print("PROTECTION scan: \(elapsed)")
        for browser in report.browsers {
            let rows = browser.traces.map { "\($0.kinds.map(\.rawValue).joined(separator: "+"))=\($0.itemCount.map(String.init) ?? "?")" }
            print("  \(browser.browser) profile#\(browser.profile == nil ? "-" : "n") fda \(browser.needsFullDiskAccess): \(rows.joined(separator: ", "))")
        }
        print("  recent: \(report.recentItems.lists.map { "\($0.kind)=\($0.itemCount.map(String.init) ?? "?")" }) fda \(report.recentItems.needsFullDiskAccess)")
        print("  wifi: \(report.wifi.networks.count) saved (open \(report.wifi.open.count), secure \(report.wifi.secure.count)) note \(report.wifi.note ?? "-")")
        print("  permissions: user \(report.permissions.user), system \(report.permissions.system), apps \(report.permissions.apps.count), "
              + "grants \(report.permissions.apps.reduce(0) { $0 + $1.grants.count })")
    }
}
