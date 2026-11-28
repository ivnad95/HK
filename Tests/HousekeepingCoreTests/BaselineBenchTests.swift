import Foundation
import os
import Testing
@testable import HousekeepingCore

/// WP1 baselines: Smart Care first-result/completion and controllable Space Lens / Cleanup cancellation latency.
/// Correctness checks always run; timing suites run when `HK_BENCH=1` (e.g. `HK_BENCH=1 swift test -c release --filter BaselineBenchTests`).
@Suite("BaselineBench")
struct BaselineBenchTests {
    static let bench = ProcessInfo.processInfo.environment["HK_BENCH"] == "1"

    private static func makeControllableFixture(folders: Int, filesPerFolder: Int) throws -> Fixture {
        let f = try Fixture()
        let app = "/Applications/Marble.app/Contents"
        _ = try f.plist("\(app)/Info.plist", ["CFBundleIdentifier": "com.marble.browser", "CFBundleName": "Marble"])
        try f.file("~/Library/Caches/com.marble.browser/Cache/f1", bytes: 8_000)
        try f.file("~/Library/Logs/com.marble.browser/app.log", bytes: 2_000)
        for folder in 0..<folders {
            for file in 0..<filesPerFolder {
                try f.file("~/Work/group-\(folder)/item-\(file).dat", bytes: 256)
            }
        }
        return f
    }

    private static func stats(_ samplesMs: [Double]) -> (median: Double, p95: Double, max: Double) {
        let sorted = samplesMs.sorted()
        guard !sorted.isEmpty else { return (0, 0, 0) }
        let median = sorted[sorted.count / 2]
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        return (median, p95, sorted.last ?? 0)
    }

    @Test func cancellationStopsScanCleanly() async throws {
        let f = try Self.makeControllableFixture(folders: 40, filesPerFolder: 25)
        defer { f.remove() }
        let progress = ScanProgress()
        var scanner = SpaceScanner()
        scanner.threadCount = 2
        scanner.willReadFolder = { _ in
            if progress.itemsVisited >= 50 { progress.cancel() }
        }
        let tree = scanner.scan(f.roots.home, name: "Home", progress: progress)
        #expect(tree.stats.wasStopped)
        #expect(tree.nodeCount >= 1)
    }

    @Test(.enabled(if: bench)) func smartCareFirstAndComplete() async throws {
        let f = try Self.makeControllableFixture(folders: 30, filesPerFolder: 30)
        defer { f.remove() }
        let runner = RecordingCommandRunner()
        var options = ClutterOptions.duplicatesOnly
        options.duplicateMinimum = 1
        let orchestrator = SmartCareOrchestrator(
            parts: Set(SmartCarePart.allCases),
            sources: .live(roots: f.roots, commands: runner, reader: runner, duplicateOptions: options)
        )

        var firstMs: [Double] = []
        var totalMs: [Double] = []
        for run in 0..<6 {
            let first = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
            let start = ContinuousClock.now
            let report = await orchestrator.scan(progress: ScanProgress()) { event in
                if case .finished = event {
                    first.withLock { if $0 == nil { $0 = .now } }
                }
            }
            let total = start.duration(to: .now)
            let firstDuration = start.duration(to: first.withLock { $0 } ?? .now)
            #expect(!report.result.wasCancelled)
            guard run > 0 else { continue } // discard 1 warm-up
            firstMs.append(Double(firstDuration.components.seconds) * 1000 + Double(firstDuration.components.attoseconds) / 1e15)
            totalMs.append(Double(total.components.seconds) * 1000 + Double(total.components.attoseconds) / 1e15)
        }
        let fStats = Self.stats(firstMs)
        let tStats = Self.stats(totalMs)
        print(String(format: "HK_BENCH WP1 smartCare (n=5, 1 warmup): first median=%.2f ms p95=%.2f ms | total median=%.2f ms p95=%.2f ms",
                     fStats.median, fStats.p95, tStats.median, tStats.p95))
    }

    @Test(.enabled(if: bench)) func spaceLensScanAndCancelLatency() async throws {
        let f = try Self.makeControllableFixture(folders: 80, filesPerFolder: 50)
        defer { f.remove() }

        var scanMs: [Double] = []
        var cancelMs: [Double] = []
        for run in 0..<6 {
            let start = ContinuousClock.now
            let full = SpaceScanner().scan(f.roots.home, name: "Home")
            let elapsed = start.duration(to: .now)
            #expect(full.stats.files >= 4_000)

            let progress = ScanProgress()
            var cancellable = SpaceScanner()
            cancellable.threadCount = 2
            let cancelledAt = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
            cancellable.willReadFolder = { _ in
                if progress.itemsVisited >= 200 {
                    cancelledAt.withLock {
                        if $0 == nil {
                            $0 = .now
                            progress.cancel()
                        }
                    }
                }
            }
            let stopped = cancellable.scan(f.roots.home, name: "Home", progress: progress)
            let cancelElapsed = (cancelledAt.withLock { $0 } ?? .now).duration(to: .now)
            #expect(stopped.stats.wasStopped)

            guard run > 0 else { continue } // discard 1 warm-up
            scanMs.append(Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
            cancelMs.append(Double(cancelElapsed.components.seconds) * 1000 + Double(cancelElapsed.components.attoseconds) / 1e15)
        }
        let sStats = Self.stats(scanMs)
        let cStats = Self.stats(cancelMs)
        print(String(format: "HK_BENCH WP1 spaceLens (n=5, 1 warmup, 4000 files): scan median=%.2f ms p95=%.2f ms | cancel median=%.2f ms p95=%.2f ms max=%.2f ms",
                     sStats.median, sStats.p95, cStats.median, cStats.p95, cStats.max))
        #expect(cStats.p95 <= 250.0)
    }

}
