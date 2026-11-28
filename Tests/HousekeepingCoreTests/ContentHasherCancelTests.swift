import Darwin
import Foundation
import os
import Testing
@testable import HousekeepingCore

/// M26 P3: a stop lands within one 1 MiB chunk of a big file, and P8: `Parallel.map` claims in runs.
@Suite("ContentHasher cancellation")
struct ContentHasherCancelTests {
    @Test func fullHashStopsWithinOneChunk() throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let size = 24 * 1024 * 1024
        let url = try fx.file("~/Movies/big.bin", contents: Data(count: size))
        let hasher = ContentHasher()
        let flag = OSAllocatedUnfairLock(initialState: 0)
        hasher.cancelled = { flag.withLock { $0 += 1; return $0 > 3 } } // cancelled from the fourth chunk on
        let start = Date()
        let result = hasher.full(path: url.path, expectedSize: Int64(size))
        let elapsed = Date().timeIntervalSince(start)
        #expect(result == .failure(.changed))
        #expect(hasher.bytesRead == 3 * 1024 * 1024)
        print("BENCH hasher stop: \(String(format: "%.4f", elapsed)) s, \(hasher.bytesRead) of \(size) bytes read")

        // Not cancelled: the whole file, one answer.
        let whole = ContentHasher()
        whole.cancelled = { false }
        #expect((try? whole.full(path: url.path, expectedSize: Int64(size)).get()) != nil)
        #expect(whole.bytesRead == Int64(size))
    }

    @Test func duplicateFinderStopsMidFile() throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let size = 16 * 1024 * 1024
        let payload = Data(count: size)
        try fx.file("~/Movies/a.bin", contents: payload)
        try fx.file("~/Movies/b.bin", contents: payload)
        let files = ["a", "b"].map { ClutterTest.file(fx.resolve("~/Movies/\($0).bin").path, size: Int64(size), inode: 0) }
        let progress = ScanProgress()
        var finder = DuplicateFinder(minimumSize: 1, progress: progress)
        finder.threadCount = 1
        let reads = OSAllocatedUnfairLock(initialState: 0)
        finder.onRead = { _ in reads.withLock { $0 += 1 }; if reads.withLock({ $0 }) == 3 { progress.cancel() } } // 3rd open = 1st full read
        let outcome = finder.find(in: files)
        #expect(outcome.groups.isEmpty)
        #expect(outcome.bytesRead < Int64(size) / 2 + 2 * Int64(ContentHasher.edge) * 2)
    }

    @Test func parallelMapClaimsEveryIndexOnceInRuns() {
        let count = 1_000
        let seen = OSAllocatedUnfairLock(initialState: [Int](repeating: 0, count: count))
        let results = Parallel.map(count: count, threads: 8, makeState: { () }) { _, index -> Int in
            seen.withLock { $0[index] += 1 }
            return index * 2
        }
        #expect(results.map { $0 ?? -1 } == (0..<count).map { $0 * 2 })
        #expect(seen.withLock { $0 }.allSatisfy { $0 == 1 })
        #expect(Parallel.map(count: 0, threads: 4, makeState: { () }) { _, index in index }.isEmpty)
        let partial = Parallel.map(count: 100, threads: 1, cancelled: { true }, makeState: { () }) { _, index in index }
        #expect(partial.allSatisfy { $0 == nil })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HK_BENCH"] == "1"))
    func claimBatchBench() {
        let count = 400_000
        for batch in [1, 16] {
            let start = Date()
            let results = Parallel.map(count: count, threads: 14, batch: batch, makeState: { () }) { _, index in index & 7 }
            print("BENCH Parallel.map \(count) items, batch \(batch): \(String(format: "%.3f", Date().timeIntervalSince(start))) s"
                  + " (\(results.count) results)")
        }
    }
}
