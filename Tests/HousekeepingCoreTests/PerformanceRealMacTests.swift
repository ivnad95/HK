import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only Performance scan of the real Mac for timing (budget ≤ 2 s). Opt-in:
/// `HK_REAL_SCAN=1 swift test --filter PerformanceRealMac`. Prints counts only, never names.
@Suite("PerformanceRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct PerformanceRealMacTests {
    @Test func performanceScanTiming() async {
        let runner = ProcessCommandRunner() // the scan only issues read-only commands (checked in the fixture tests)
        let clock = ContinuousClock()
        var report: PerformanceReport?
        let elapsed = await clock.measure { report = await PerformanceScanner(roots: .system, runner: runner).scan() }
        guard let report else { return }
        let items = report.launchItems.items
        print("PERFORMANCE scan: \(elapsed) — launch items \(items.count) (flagged \(items.filter(\.isFlagged).count), "
              + "missing target \(items.filter { !$0.targetExists && $0.target.checkedPath != nil }.count), "
              + "loaded \(items.filter(\.isLoaded).count), disabled \(items.filter(\.isDisabled).count)), "
              + "Apple hidden \(report.launchItems.hiddenAppleCount), denied \(report.launchItems.deniedFolders), "
              + "snapshots \(report.estimates.snapshots.count), purgeable \(report.estimates.purgeableBytes ?? -1), "
              + "mail index \(report.estimates.mailIndex != nil) fda \(report.estimates.mailNeedsFullDiskAccess)")
        for kind in LaunchItemKind.allCases {
            let ofKind = items.filter { $0.kind == kind }
            let signing = Dictionary(grouping: ofKind, by: { "\($0.signing)".prefix(while: { $0 != "(" }) }).mapValues(\.count)
            print("  \(kind): \(ofKind.count) \(signing)")
        }
        // Login items are not timed here: `sfltool dumpbtm` raises an administrator prompt, so the app
        // only runs it when the user clicks "Show Login Items".
    }
}
