import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// M18 engine groundwork: the walker's "last change inside" and shared-bytes figures.
@Suite("CleanupEngine")
struct CleanupEngineTests {
    @Test func walkerRecordsNewestChangeInside() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let old = try fx.file("~/tree/old.bin", bytes: 4_000)
        let fresh = try fx.file("~/tree/sub/fresh.bin", bytes: 4_000)
        try setModified(old, Date(timeIntervalSince1970: 1_600_000_000))
        try setModified(fresh, Date(timeIntervalSince1970: 1_700_000_000))
        let totals = FileWalker().measure(fx.resolve("~/tree"))
        #expect(totals.newest == 1_700_000_000)
        #expect(FileWalker().measure(old).newest == 1_600_000_000) // a file given as the root
        #expect(FileWalker().measure(try fx.dir("~/empty")).newest == 0)
    }

    @Test func clonesAndHardLinksCountAsShared() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let original = try fx.file("~/cache/a.bin", bytes: 256_000)
        try fx.file("~/cache/plain.bin", bytes: 64_000)
        let clone = fx.resolve("~/projects/a-clone.bin")
        try fx.dir("~/projects")
        try #require(clonefile(original.path, clone.path, 0) == 0, "clonefile: \(errno)")
        try fx.file("~/other/b.bin", bytes: 128_000)
        try #require(link(fx.resolve("~/other/b.bin").path, fx.resolve("~/cache/b-link.bin").path) == 0)

        var walker = FileWalker()
        walker.measuresSharing = true
        let cache = walker.measure(fx.resolve("~/cache"))
        let alloc = { (url: URL) in FileWalker().measure(url).allocated }
        // The clone source and the hard link may stay on disk; the plain file can't.
        #expect(cache.shared == alloc(original) + alloc(fx.resolve("~/other/b.bin")))
        #expect(cache.shared < cache.allocated)
        #expect(walker.measure(original).shared == alloc(original)) // a file given as the root
        #expect(walker.measure(fx.resolve("~/cache/plain.bin")).shared == 0)
        // Without measuresSharing only hard links count.
        #expect(FileWalker().measure(fx.resolve("~/cache")).shared == alloc(fx.resolve("~/other/b.bin")))
    }

    func setModified(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }
}
