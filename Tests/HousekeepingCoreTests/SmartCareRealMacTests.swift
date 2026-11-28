import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only Smart Care run on the real Mac, for timing against the SPEC budget (warm combined
/// scan ≤ 15 s). Opt-in only: `HK_REAL_SCAN=1 swift test --filter SmartCareRealMac`. Only
/// read-only commands run (hdiutil info, launchctl print, tmutil listlocalsnapshots, networksetup -list…).
@Suite("SmartCareRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct SmartCareRealMacTests {
    @Test func combinedScanTiming() async {
        let runner = ProcessCommandRunner()
        // M19: one in-memory content memo across both runs (nothing is written to the real app data).
        let sources = SmartCareSources.live(roots: .system, commands: runner, reader: runner,
                                            isInstalledElsewhere: { LaunchServicesLookup.isInstalled(bundleID: $0) },
                                            memo: ContentMemo(fileURL: nil))
        let orchestrator = SmartCareOrchestrator(parts: Set(SmartCarePart.allCases), sources: sources)
        for run in ["first", "warm"] {
            let progress = ScanProgress()
            let start = ContinuousClock.now
            let report = await orchestrator.scan(progress: progress)
            let elapsed = ContinuousClock.now - start
            let bytes = { (value: Int64) in ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
            print("SMARTCARE \(run) run: \(elapsed), entries \(progress.itemsVisited), combined \(bytes(report.result.totalSize)), "
                  + "\(report.result.allItems.count) items, preselected \(bytes(report.result.allItems.filter(\.selected).reduce(0) { $0 + $1.allocatedSize })), "
                  + "merged \(report.merged), nested \(report.nested), sets \(report.sets.count)")
            for summary in report.summaries {
                print("  \(summary.part.rawValue): \(String(format: "%.2f", summary.seconds)) s, \(summary.items) items, "
                      + "\(bytes(summary.bytes))" + (summary.needsFullDiskAccess ? ", needs Full Disk Access" : "")
                      + (summary.privacy.map { ", \($0.traces) traces in \($0.browsers.count) browsers" } ?? "")
                      + (summary.startup.map { ", \($0.attention) of \($0.total) startup items need a look" } ?? ""))
            }
            let ids = report.result.categories.map(\.id)
            #expect(Set(ids).count == ids.count)
        }
    }
}
