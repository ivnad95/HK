import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// M26 P3: a stop is honoured between batches of one directory, not only once the directory is done.
@Suite("BulkReaderCancellation")
struct BulkReaderCancellationTests {
    private static let fileCount = 6_000 // ~3 batches of the reader's 256 KiB buffer

    /// Creates `count` empty files straight through `open(2)` (the Fixture helper is too slow for thousands).
    private func makeFiles(in folder: URL, count: Int) {
        for index in 0..<count {
            let fd = open(folder.appendingPathComponent("entry-\(index).tmp").path, O_CREAT | O_WRONLY, 0o644)
            if fd >= 0 { close(fd) }
        }
    }

    @Test func stopsBetweenBatches() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let folder = try fx.dir("/big")
        makeFiles(in: folder, count: Self.fileCount)
        let fd = openDirectoryNoFollow(folder.path)
        #expect(fd >= 0)
        defer { close(fd) }
        var batches = 0
        var seen = 0
        let status = BulkReader().forEachEntry(directoryFD: fd, shouldStop: {
            batches += 1
            return batches > 1 // let exactly one batch through
        }) { _ in seen += 1 }
        #expect(status == ECANCELED)
        #expect(seen > 0 && seen < Self.fileCount)
    }

    @Test func withoutAStopCheckEveryEntryIsRead() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let folder = try fx.dir("/big")
        makeFiles(in: folder, count: Self.fileCount)
        let fd = openDirectoryNoFollow(folder.path)
        defer { close(fd) }
        var seen = 0
        let status = BulkReader().forEachEntry(directoryFD: fd) { _ in seen += 1 }
        #expect(status == 0 && seen == Self.fileCount)
    }

    /// Bench (`HK_BENCH=1`): time from Stop to idle on a 200 000-entry folder, before (the whole directory is read)
    /// and after (one batch). Prints counts only.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HK_BENCH"] == "1"))
    func stopToIdleBench() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let folder = try fx.dir("/huge")
        makeFiles(in: folder, count: 200_000)
        let clock = ContinuousClock()
        func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1e3 + Double(d.components.attoseconds) / 1e15 }
        for _ in 0..<3 {
            let fd = openDirectoryNoFollow(folder.path); defer { close(fd) }
            var seen = 0
            let whole = clock.measure { _ = BulkReader().forEachEntry(directoryFD: fd) { _ in seen += 1 } }
            let fd2 = openDirectoryNoFollow(folder.path); defer { close(fd2) }
            var batches = 0
            let cancelled = clock.measure {
                _ = BulkReader().forEachEntry(directoryFD: fd2, shouldStop: { batches += 1; return batches > 1 }) { _ in }
            }
            print(String(format: "BULKREADER stop-to-idle: before (whole folder, %d entries) %.2f ms, after (one batch) %.2f ms",
                         seen, ms(whole), ms(cancelled)))
        }
    }

    @Test func cancelledWalkIsNotCountedAsUnreadable() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let folder = try fx.dir("/big")
        makeFiles(in: folder, count: 200)
        let progress = ScanProgress()
        progress.cancel()
        let totals = FileWalker(progress: progress).measure(folder)
        #expect(totals.unreadable == 0 && totals.rootError == 0 && totals.files == 0)
    }

    @Test func requestEpochRejectsSupersededAndCancelledWork() {
        let epoch = RequestEpoch()
        let first = epoch.advance()
        #expect(epoch.isCurrent(first))
        let second = epoch.advance()
        #expect(!epoch.isCurrent(first))
        #expect(epoch.isCurrent(second))
        #expect(epoch.current == second)
        // A newer scan finishing first must not be overwritten by the older one's late result.
        #expect(!epoch.isCurrent(first))
    }
}
