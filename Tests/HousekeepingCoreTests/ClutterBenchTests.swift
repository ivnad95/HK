import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// M26 B3: read-only My Clutter scans of the real home folder with the real content memo (read, never saved), first
/// and warm, with the stage split; then Smart Care's duplicates-only scan. Opt-in only:
/// `HK_BENCH=1 swift test -c release --filter ClutterBench`. Never acts on anything.
@Suite("ClutterBench", .enabled(if: ProcessInfo.processInfo.environment["HK_BENCH"] == "1"))
struct ClutterBenchTests {
    static func line(_ label: String, _ report: ClutterReport, total: Duration) -> String {
        let s = report.stats
        func f(_ seconds: Double) -> String { String(format: "%.2f", seconds) }
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        return "BENCH \(label): \(total) total · walk \(f(s.walkSeconds)) s (\(s.filesSeen) files, \(s.directories) dirs)"
            + " · memo load \(f(s.memoLoadSeconds)) s"
            + " · dup \(f(s.duplicateSeconds)) s [partial \(f(s.partialSeconds)) (\(size(s.partialBytes))),"
            + " full \(f(s.fullSeconds)) (\(s.fullHashed) files, \(s.fullFromMemo) memo)]"
            + " · similar \(f(s.similarSeconds)) s [fingerprint \(f(s.similarFingerprintSeconds))"
            + " (\(s.imagesHashed) images, \(s.imagesFromMemo) memo), cluster \(f(s.similarClusterSeconds))]"
            + " · guard \(f(s.guardSeconds)) s · build \(f(s.buildSeconds)) s"
            + " · sets \(report.duplicateSets.count)/\(report.similarSets.count)"
            + " · items \(report.result.allItems.count)"
    }

    @Test func homeScanFirstAndWarm() async {
        var scanner = ClutterScanner(roots: .system)
        scanner.memo = ContentMemo(roots: .system) // read from the app's data; this bench never saves it
        for run in ["first", "warm"] {
            let start = ContinuousClock.now
            let report = await scanner.scan()
            print(Self.line("home \(run)", report, total: ContinuousClock.now - start))
        }
        var duplicates = ClutterScanner(roots: .system, options: .duplicatesOnly)
        duplicates.memo = scanner.memo
        let start = ContinuousClock.now
        let report = await duplicates.scan()
        print(Self.line("duplicates-only", report, total: ContinuousClock.now - start))
    }

    /// Stages on their own, several times, min and median: other builds on the Mac make single runs noisy.
    @Test func stagesRepeated() async {
        let scanner = ClutterScanner(roots: .system)
        guard let realTarget = PathUtils.realPath(scanner.target.path) else { return }
        let context = ClutterContext(scanner: scanner, realTarget: realTarget, progress: ScanProgress())
        let inventory = context.walker.walk(realTarget)
        let walks = Self.repeated(5) { _ = context.walker.walk(realTarget) }
        print("BENCH walk ×5: " + Self.summary(walks) + " (\(inventory.files.count) recorded, \(inventory.emptyFiles.count) empty)")
        var single = context.walker
        single.threadCount = 1
        print("BENCH walk 1 thread ×5: " + Self.summary(Self.repeated(5) { _ = single.walk(realTarget) }))
        let paths = inventory.files.prefix(10_000).map(\.path)
        let guards = Self.repeated(5) { _ = context.guardChecks(paths) }
        print("BENCH guard ×5 (\(paths.count) paths): " + Self.summary(guards))
        let memo = ContentMemo(roots: .system)
        let start = Date()
        _ = memo.count
        print("BENCH memo load: \(String(format: "%.3f", Date().timeIntervalSince(start))) s (\(memo.count) entries)")
    }

    /// Wall and process CPU seconds (user + system) per repetition; CPU time is what a crowded Mac can't inflate much.
    struct Run { var wall = 0.0, user = 0.0, system = 0.0 }

    static func repeated(_ times: Int, _ body: () -> Void) -> [Run] {
        (0..<times).map { _ in
            let start = Date(), before = cpuSeconds()
            body()
            let after = cpuSeconds()
            return Run(wall: Date().timeIntervalSince(start), user: after.user - before.user, system: after.system - before.system)
        }
    }

    static func cpuSeconds() -> (user: Double, system: Double) {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return (seconds(usage.ru_utime), seconds(usage.ru_stime))
    }

    static func summary(_ runs: [Run]) -> String {
        func f(_ value: Double) -> String { String(format: "%.3f", value) }
        func minMedian(_ values: [Double]) -> String {
            let sorted = values.sorted()
            return "min \(f(sorted[0])) med \(f(sorted[sorted.count / 2]))"
        }
        return "wall \(minMedian(runs.map(\.wall))) · user \(minMedian(runs.map(\.user))) · sys \(minMedian(runs.map(\.system)))"
            + " [user " + runs.map { String(format: "%.2f", $0.user) }.joined(separator: " ") + "]"
    }
}
