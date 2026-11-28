import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only scans of the real Mac, for timing against SPEC budgets. Opt-in only:
/// `HK_REAL_SCAN=1 swift test --filter RealMacScan`. Never acts on anything.
@Suite("RealMacScan", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct RealMacScanTests {
    @Test func cleanupScanTiming() async {
        let progress = ScanProgress()
        let clock = ContinuousClock()
        let start = clock.now
        // M18: when the first partial result appears, and what's still measuring then.
        let watcher = Task {
            var seen = 0
            while !Task.isCancelled {
                if let partial = progress.partial, partial.version != seen {
                    seen = partial.version
                    let waiting = partial.result.categories.filter(\.isMeasuring).map(\.id)
                    print("  partial v\(seen) at \(clock.now - start): measuring \(waiting.joined(separator: ", "))")
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        var result: ModuleResult?
        let elapsed = await clock.measure {
            result = await CleanupScanner(roots: .system).scan(progress: progress, partialAfter: .seconds(3))
        }
        watcher.cancel()
        guard let result else { return }
        print("CLEANUP full scan: \(elapsed), entries visited: \(progress.itemsVisited)")
        for category in result.categories {
            let size = ByteCountFormatter.string(fromByteCount: category.totalSize, countStyle: .file)
            let ticked = ByteCountFormatter.string(fromByteCount: category.items.filter(\.selected)
                .reduce(0) { $0 + $1.allocatedSize }, countStyle: .file)
            let shared = category.items.reduce(Int64(0)) { $0 + $1.sharedSize }
            print("  \(category.id): \(category.items.count) items, \(size), ticked \(ticked)"
                  + (shared > 0 ? ", shared \(ByteCountFormatter.string(fromByteCount: shared, countStyle: .file))" : "")
                  + (category.needsPermission.map { " needs \($0)" } ?? "")
                  + (category.unreadableCount > 0 ? " unreadable \(category.unreadableCount)" : ""))
        }
    }

    @Test func cachesAndLogsTiming() {
        let roots = Roots.system
        let urls = ["Library/Caches", "Library/Logs"].flatMap { folder -> [URL] in
            (try? DirectoryListing.list(roots.home(folder)).get().map(\.url)) ?? []
        }
        let progress = ScanProgress()
        let start = ContinuousClock.now
        let totals = FileWalker(progress: progress).measure(urls)
        let elapsed = ContinuousClock.now - start
        let files = totals.reduce(0) { $0 + $1.files }
        let bytes = totals.reduce(Int64(0)) { $0 + $1.allocated }
        print("CACHES+LOGS walk: \(elapsed), files \(files), dirs \(totals.reduce(0) { $0 + $1.directories }), "
              + "allocated \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)), "
              + "unreadable \(totals.reduce(0) { $0 + $1.unreadable })")
    }
}

extension RealMacScanTests {
    @Test func brokenItemDetails() async {
        let result = await CleanupScanner(roots: .system).scan()
        let ids = ProcessInfo.processInfo.environment["HK_DETAIL_IDS"]?.split(separator: ",").map(String.init)
            ?? ["brokenPreferences", "brokenLaunchItems"]
        for id in ids {
            for item in result.categories.first(where: { $0.id == id })?.items ?? [] {
                print("  \(id): \(item.url.path) | \(item.title) | \(item.detail ?? "") | risk \(item.risk) canTrash \(item.canTrash)"
                      + " | \(DiskSpaceFormat.bytes(item.allocatedSize)) | last \(item.lastUsed.map { "\(Int(Date().timeIntervalSince($0) / 86_400)) d" } ?? "-")")
            }
        }
    }
}
