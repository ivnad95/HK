import CryptoKit
import Foundation
import Testing
@testable import HousekeepingCore

/// M19: the content memo lets repeat scans skip reading unchanged files, and never trusts a changed one.
@Suite("ContentMemo")
struct ContentMemoTests {
    static func populate(_ fx: Fixture) throws -> (original: URL, copy: URL) {
        let data = ClutterTest.random(300_000) // bigger than head + tail, so the full stage runs
        let original = try fx.file("~/work/data.bin", contents: data)
        let copy = try fx.file("~/backup/data-copy.bin", contents: data)
        try MyClutterImageTests.write(MyClutterImageTests.picture(width: 640, height: 480), to: fx.resolve("~/photos/sunset.png"))
        try MyClutterImageTests.write(MyClutterImageTests.picture(width: 640, height: 480, brightness: 0.04),
                                      to: fx.resolve("~/photos/sunset-edit.png"))
        return (original, copy)
    }

    @Test func repeatScanAnswersFromTheMemo() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        _ = try Self.populate(fx)
        let memoURL = fx.roots.appData.appendingPathComponent("content-memo.json")
        var scanner = ClutterTest.scanner(fx)
        scanner.memo = ContentMemo(fileURL: memoURL)
        let first = await scanner.scan()
        #expect(first.stats.fullHashed > 0 && first.stats.fullFromMemo == 0)
        #expect(first.stats.imagesHashed == 2 && first.stats.imagesFromMemo == 0)
        #expect(!FileManager.default.fileExists(atPath: memoURL.path)) // the scan itself never writes
        #expect(scanner.memo?.save() == true)

        scanner.memo = ContentMemo(fileURL: memoURL) // as after a relaunch
        let second = await scanner.scan()
        #expect(second.stats.fullFromMemo == first.stats.fullHashed)
        #expect(second.stats.imagesFromMemo == 2)
        #expect(second.duplicateSets.count == first.duplicateSets.count && first.duplicateSets.count == 1)
        #expect(second.similarSets.count == first.similarSets.count && first.similarSets.count == 1)
        #expect(second.stats.bytesRead < first.stats.bytesRead)
    }

    /// A file rewritten in the middle (same head, tail and size) with its modification date put back: the change time
    /// still moves, so the memo misses and the copies are no longer duplicates.
    @Test func changedFileIsReadAgainEvenWithItsOldDate() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let files = try Self.populate(fx)
        let memo = ContentMemo(fileURL: nil)
        var scanner = ClutterTest.scanner(fx)
        scanner.memo = memo
        #expect(await scanner.scan().duplicateSets.count == 1)

        let oldDate = try #require(try FileManager.default.attributesOfItem(atPath: files.copy.path)[.modificationDate] as? Date)
        let handle = try FileHandle(forWritingTo: files.copy)
        try handle.seek(toOffset: 150_000)
        try handle.write(contentsOf: Data(repeating: 0x5A, count: 4_096))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: files.copy.path)

        let after = await scanner.scan()
        #expect(after.duplicateSets.isEmpty)
        #expect(after.stats.fullFromMemo == 1) // only the untouched original
    }

    @Test func storedPartialDigestMustMatch() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let file = try fx.file("~/x.bin", bytes: 1_000)
        let memo = ContentMemo(fileURL: nil)
        let probe = try #require(memo.probe(file.path))
        let partialA = SHA256.hash(data: Data("a".utf8)), partialB = SHA256.hash(data: Data("b".utf8))
        memo.remember(full: Data([1, 2, 3]), partial: partialA, for: probe)
        #expect(memo.full(probe, partial: partialA) == Data([1, 2, 3]))
        #expect(memo.full(probe, partial: partialB) == nil)
        #expect(memo.probe(fx.resolve("~/missing").path) == nil)
        #expect(memo.probe(try fx.dir("~/folder").path) == nil) // only regular files
    }

    /// Review fixes: a hit is a change worth saving (recency decides what's kept); saves let go of the in-memory copy
    /// only when no scan is using it, and the next use reads the file again.
    @Test func hitsAreSavedAndIdleMemoIsReleased() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let file = try fx.file("~/x.bin", bytes: 1_000)
        let url = fx.roots.appData.appendingPathComponent("content-memo.json")
        let partial = SHA256.hash(data: Data("p".utf8))
        let first = ContentMemo(fileURL: url)
        let probe = try #require(first.probe(file.path))
        first.remember(full: Data([7]), partial: partial, for: probe)
        #expect(first.save())
        #expect(!first.isLoaded) // idle: let go after writing

        let second = ContentMemo(fileURL: url) // next launch: run 2
        let modified = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        second.beginScan()
        #expect(second.full(probe, partial: partial) == Data([7]))
        Thread.sleep(forTimeInterval: 0.01)
        #expect(second.save())
        #expect(second.isLoaded) // a scan is still using it
        second.endScan()
        let after = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        #expect(after != modified) // the hit's new recency was written
        #expect(second.save() && !second.isLoaded)
        #expect(second.full(probe, partial: partial) == Data([7])) // read back from the file
    }

    /// A scan starts with a fresh volume lookup (another drive can get an ejected one's device number).
    @Test func eachScanLooksVolumesUpAgain() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let file = try fx.file("~/x.bin", bytes: 1_000)
        let memo = ContentMemo(fileURL: nil)
        _ = memo.probe(file.path)
        #expect(memo.knownVolumes == 1)
        memo.beginScan()
        #expect(memo.knownVolumes == 0)
        memo.endScan()
    }

    /// Only APFS and HFS+ keep persistent inode numbers and a separate change time; elsewhere files are always read.
    @Test func onlyTrustedFileSystems() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let file = try fx.file("~/x.bin", bytes: 1_000)
        #expect(ContentMemo.fileSystemType(file.path) == "apfs")
        #expect(ContentMemo.trustedFileSystems == ["apfs", "hfs"])
        for untrusted in ["exfat", "msdos", "smbfs", "nfs", "afpfs", "webdav", "ntfs"] {
            #expect(!ContentMemo.trustedFileSystems.contains(untrusted))
        }
    }

    @Test func corruptMemoStartsEmptyAndIsKeptAside() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = try fx.file("~/Library/Application Support/Housekeeping/content-memo.json", contents: Data("{oops".utf8))
        let memo = ContentMemo(fileURL: url)
        #expect(memo.count == 0)
        let aside = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(aside.contains { $0.hasPrefix("content-memo.corrupt-") })
    }
}
