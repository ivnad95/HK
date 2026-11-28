import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only My Clutter scan of the real home folder, for timing against the SPEC budget
/// (duplicates over 100k files ≤ 60 s cold). Opt-in only:
/// `HK_REAL_SCAN=1 swift test --filter MyClutterRealMac`. Never acts on anything.
@Suite("MyClutterRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct MyClutterRealMacTests {
    @Test func homeScanTiming() async {
        let progress = ScanProgress()
        let start = ContinuousClock.now
        let report = await ClutterScanner(roots: .system).scan(progress: progress)
        let elapsed = ContinuousClock.now - start
        let stats = report.stats
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        print("""
        MYCLUTTER home scan: \(elapsed) total
          walk \(String(format: "%.2f", stats.walkSeconds)) s: \(stats.filesSeen) files, \(stats.directories) dirs, \
        \(stats.packages) packages, \(stats.placeholders) placeholders, \(stats.unreadable) unreadable
          duplicates \(String(format: "%.2f", stats.duplicateSeconds)) s: \(stats.duplicateCandidates) same-size candidates, \
        \(stats.fullHashed) full hashes, \(size(stats.bytesRead)) read, \(report.duplicateSets.count) sets, \
        \(size(report.duplicateSets.reduce(0) { $0 + $1.reclaimable })) reclaimable
          similar \(String(format: "%.2f", stats.similarSeconds)) s: \(stats.imagesHashed) images, \
        \(report.similarSets.count) groups, capped \(stats.imagesCapped)
          large & old: \(report.items(in: "large.").count) items, spotlight \(stats.spotlight), capped \(stats.largeCapped)
          downloads: \(report.items(in: "downloads.").count) items in \
        \(report.result.categories.filter { $0.id.hasPrefix("downloads.") }.count) sources
          duplicates listed: \(report.items(in: "dupes.").count) items, not downloaded: \(report.items(in: "dupes.icloud").count)
          recommended: \(report.result.allItems.filter(\.selected).count) items
          report build \(String(format: "%.2f", stats.buildSeconds)) s
        """)
        #expect(ClutterSelection.keepsOneOfEach(Set(report.result.allItems.filter(\.selected).map(\.id)), sets: report.sets))
        let everything = Set(report.result.allItems.filter(\.canTrash).map(\.id))
        #expect(ClutterSelection.keepsOneOfEach(ClutterSelection.constrain(old: [], proposed: everything, sets: report.sets),
                                                sets: report.sets))
    }

    @Test func spotlightLargeFiles() {
        let start = ContinuousClock.now
        let outcome = SpotlightSearch.largeItems(in: Roots.system.home.path, minimumSize: 10_000_000)
        if case .hits(let hits) = outcome {
            print("MYCLUTTER spotlight: \(hits.count) hits ≥ 10 MB in \(ContinuousClock.now - start), "
                  + "\(hits.filter { $0.lastUsed != nil }.count) with a last-used date")
        } else {
            print("MYCLUTTER spotlight unavailable: \(outcome)")
        }
    }
}

extension MyClutterRealMacTests {
    /// M19: the same scan twice with one in-memory content memo (nothing is written to the real app data).
    @Test func repeatScanWithMemo() async {
        var scanner = ClutterScanner(roots: .system)
        scanner.memo = ContentMemo(fileURL: nil)
        for run in ["first", "repeat"] {
            let start = ContinuousClock.now
            let report = await scanner.scan()
            let s = report.stats
            func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
            print("MYCLUTTER \(run): \(ContinuousClock.now - start) · walk \(String(format: "%.2f", s.walkSeconds)) s"
                  + " · partial \(String(format: "%.2f", s.partialSeconds)) s (\(size(s.partialBytes)))"
                  + " · full \(String(format: "%.2f", s.fullSeconds)) s (\(s.fullHashed) files, \(s.fullFromMemo) from memo)"
                  + " · read \(size(s.bytesRead)) · similar \(String(format: "%.2f", s.similarSeconds)) s"
                  + " (\(s.imagesHashed) images, \(s.imagesFromMemo) from memo) · sets \(report.duplicateSets.count)/\(report.similarSets.count)")
        }
    }
}
