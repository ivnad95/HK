import Foundation
import Testing
@testable import HousekeepingCore

/// M26 P6 bench: a read-only full Cleanup scan of this Mac, 3×, with the per-category table (IDs only, never
/// paths). Opt-in: `HK_BENCH=1 swift test -c release --filter CleanupBenchRealMac`.
/// `HK_BENCH_WALK_THREADS=n` and `HK_BENCH_MAX_WALKS=n` drive the A/B knobs of `CleanupScanner`.
@Suite("CleanupBenchRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_BENCH"] == "1"))
struct CleanupBenchRealMacTests {
    @Test func fullCleanupScanTiming() async {
        let clock = ContinuousClock()
        var runs: [Double] = []
        var table: [(id: String, seconds: Double)] = []
        for run in 0..<3 {
            var scanner = CleanupScanner(roots: .system, options: CleanupOptions(fullDiskAccess: true))
            let timings = CleanupTimings()
            scanner.timings = timings
            var result: ModuleResult?
            let elapsed = await clock.measure { result = await scanner.scan() }
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            runs.append(seconds)
            table = timings.table
            let items = result?.categories.reduce(0) { $0 + $1.items.count } ?? 0
            print(String(format: "CLEANUP bench run %d: %.2f s, %d items in %d categories", run + 1, seconds, items,
                         result?.categories.count ?? 0))
        }
        print(String(format: "CLEANUP bench: min %.2f s, median %.2f s, max %.2f s",
                     runs.min() ?? 0, runs.sorted()[1], runs.max() ?? 0))
        for row in table.prefix(10) { print(String(format: "  %-22@ %7.3f s", row.id, row.seconds)) }
    }
}
