import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

@Suite("MyClutter lenses")
struct MyClutterLensTests {
    static func setXattr(_ url: URL, _ name: String, _ data: Data) {
        let status = data.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
        #expect(status == 0)
    }

    static func whereFroms(_ urls: [String]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: urls, format: .binary, options: 0)
    }

    @Test func downloadsAreGroupedBySiteAndApp() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let release = try fx.file("~/Downloads/tool-1.2.dmg", bytes: 3_000)
        Self.setXattr(release, DownloadOrigins.whereFromsAttribute, try Self.whereFroms(
            ["https://objects.example-cdn.net/tool-1.2.dmg", "https://www.github.com/acme/tool/releases"]))
        Self.setXattr(release, DownloadOrigins.quarantineAttribute, Data("0083;66a1b2c3;Safari;7B2E".utf8))
        let paper = try fx.file("~/Downloads/paper.pdf", bytes: 2_000)
        Self.setXattr(paper, DownloadOrigins.whereFromsAttribute, try Self.whereFroms(["https://journal.example.org/p.pdf"]))
        let invoice = try fx.file("~/Downloads/invoice.pdf", bytes: 1_000)
        Self.setXattr(invoice, DownloadOrigins.whereFromsAttribute, try Self.whereFroms(["message:%3C1234@mail.example%3E"]))
        Self.setXattr(invoice, DownloadOrigins.quarantineAttribute, Data("0081;66a1b2c3;Mail;".utf8))
        let shared = try fx.file("~/Downloads/photo.heic", bytes: 1_000)
        Self.setXattr(shared, DownloadOrigins.quarantineAttribute, Data("0081;66a1b2c3;sharingd;".utf8))
        try fx.file("~/Downloads/notes.txt", bytes: 500)
        try fx.file("~/Downloads/Unzipped/a.txt", bytes: 4_000)
        try fx.file("~/Downloads/.hidden", bytes: 500)

        let report = await ClutterTest.scanner(fx).scan()
        #expect(report.includesDownloads)
        let categories = report.result.categories.filter { $0.id.hasPrefix("downloads.") }
        let titles = Dictionary(uniqueKeysWithValues: categories.map { ($0.info.title, Set($0.items.map(\.title))) })
        #expect(titles["github.com"] == ["tool-1.2.dmg"], "the referring page names the site")
        #expect(titles["journal.example.org"] == ["paper.pdf"])
        #expect(titles["Mail"] == ["invoice.pdf"])
        #expect(titles["AirDrop"] == ["photo.heic"])
        #expect(titles["Unknown Source"] == ["notes.txt", "Unzipped"])
        #expect(categories.last?.info.title == "Unknown Source")
        #expect(categories.allSatisfy { $0.info.actionable && $0.items.allSatisfy { $0.canTrash && !$0.selected } },
                "Downloads can be moved to the Trash, but nothing is preselected")
        let tool = try #require(categories.flatMap(\.items).first { $0.title == "tool-1.2.dmg" })
        #expect(tool.lastUsed == Date(timeIntervalSince1970: TimeInterval(0x66a1b2c3)))
        #expect(tool.detail?.contains("via Safari") == true)
        #expect(categories.flatMap(\.items).first { $0.title == "Unzipped" }?.allocatedSize ?? 0 >= 4_000)
    }

    @Test func downloadsAreSkippedWhenOutsideTheTarget() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        try fx.file("~/Downloads/a.zip", bytes: 1_000)
        let desktop = try fx.dir("~/Desktop")
        let report = await ClutterTest.scanner(fx, target: desktop).scan()
        #expect(!report.includesDownloads)
        #expect(!report.result.categories.contains { $0.id.hasPrefix("downloads.") })
    }

    /// M22 D6: M21 ticks stale unfinished downloads and installers of installed apps; the text says so.
    @Test func finishedWithDownloadsArePreselectedAndTheTextSaysSo() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        try fx.dir("/Applications/Foo.app")
        try fx.dir("~/Downloads/Foo Installer.app")
        try fx.file("~/Downloads/big.zip.crdownload", bytes: 2_000)
        try CleanupDeveloperTests.age(fx, "~/Downloads/big.zip.crdownload", days: 2)
        try fx.file("~/Downloads/notes.txt", bytes: 500)
        let report = await ClutterTest.scanner(fx).scan()
        let category = try #require(report.result.categories.first { $0.id == DownloadOrigins.Source.unknown.id })
        #expect(Set(category.items.filter(\.selected).map(\.title)) == ["big.zip.crdownload", "Foo Installer.app"])
        #expect(!category.info.explanation.contains("Nothing here is preselected"))
        #expect(category.info.explanation.contains("preselected"))
    }

    @Test func fileKindFacets() {
        let cases: [(String, FileKind)] = [
            ("a.zip", .archives), ("b.dmg", .archives), ("c.tar.gz", .archives), ("d.rar", .archives), ("e.pkg", .archives),
            ("f.pdf", .documents), ("g.docx", .documents), ("h.key", .documents), ("i.txt", .documents),
            ("j.mov", .videos), ("k.mp4", .videos), ("l.mkv", .videos),
            ("m.jpg", .images), ("n.HEIC", .images), ("o.cr2", .images),
            ("p.mp3", .other), ("q", .other), ("r.sqlite", .other),
        ]
        for (name, kind) in cases { #expect(FileTypes.kind(ofName: name) == kind, "\(name)") }
        #expect(FileTypes.kind(ofName: "Big.sparsebundle", isDirectory: true) == .archives)
        #expect(FileTypes.kind(ofName: "Racer.app", isDirectory: true) == .other)
        for package in ["Racer.app", "Photos Library.photoslibrary", "Kit.framework", "Deck.key", "Notes.rtfd", "x.fcpbundle"] {
            #expect(FileTypes.isPackage(directoryName: package), "\(package)")
        }
        for folder in ["Projects", "node_modules", "v1.2", "Assets.xcassets"] {
            #expect(!FileTypes.isPackage(directoryName: folder), "\(folder)")
        }
    }

    @Test func sizeBandsAndAccessAges() {
        #expect(SizeBand(bytes: 1_500_000_000) == .huge)
        #expect(SizeBand(bytes: 1_000_000_000) == .large)
        #expect(SizeBand(bytes: 150_000_000) == .large)
        #expect(SizeBand(bytes: 100_000_000) == .small)
        #expect(SizeBand(bytes: 12_000_000) == .small)
        let now = Date()
        let days = { (count: Double) in now.addingTimeInterval(-count * 86_400) }
        #expect(AccessAge.any.matches(nil, now: now))
        #expect(AccessAge.week.matches(days(8), now: now) && !AccessAge.week.matches(days(6), now: now))
        #expect(AccessAge.month.matches(days(31), now: now) && !AccessAge.month.matches(days(29), now: now))
        #expect(AccessAge.halfYear.matches(days(200), now: now) && !AccessAge.halfYear.matches(days(100), now: now))
        #expect(!AccessAge.week.matches(nil, now: now), "an unknown date never counts as old")
    }

    @Test func largeAndOldUsesTheWalkWhenSpotlightHasNothing() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let video = try fx.file("~/Movies/trip.mov", contents: ClutterTest.random(1_500_000))
        try ClutterTest.setDates(video, created: ClutterTest.daysAgo(300))
        try fx.file("~/Desktop/small.zip", contents: ClutterTest.random(200_000))
        let report = await ClutterTest.scanner(fx).scan()
        #expect(report.stats.spotlight == .empty)
        let items = report.items(in: "large.")
        #expect(items.map(\.title) == ["trip.mov"])
        #expect(items[0].category == "large.videos" && !items[0].selected, "Large & Old never preselects")
        let facet = try #require(report.facets[video.path])
        #expect(facet.kind == .videos && facet.sizeBand == .small)
        #expect(AccessAge.halfYear.matches(facet.lastAccess), "300 days untouched, and scanning didn't touch it")
    }

    @Test func largeAndOldTakesLastUsedDatesFromSpotlight() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let archive = try fx.file("~/Downloads/backup.zip", contents: ClutterTest.random(1_200_000))
        let old = ClutterTest.daysAgo(400)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: archive.path)
        var times = [timespec(tv_sec: Int(old.timeIntervalSince1970), tv_nsec: 0),
                     timespec(tv_sec: Int(old.timeIntervalSince1970), tv_nsec: 0)]
        #expect(utimensat(AT_FDCWD, archive.path, &times, 0) == 0)
        let hidden = try fx.file("~/.stash/huge.bin", contents: ClutterTest.random(1_100_000))
        let outside = try fx.file("/opt/other.bin", contents: ClutterTest.random(1_100_000))
        let lastUsed = ClutterTest.daysAgo(200)
        let hits = [SpotlightHit(path: archive.path, size: 1_200_000, lastUsed: lastUsed),
                    SpotlightHit(path: hidden.path, size: 1_100_000, lastUsed: nil),
                    SpotlightHit(path: outside.path, size: 1_100_000, lastUsed: nil)]
        let report = await ClutterTest.scanner(fx, spotlight: { _, _ in .hits(hits) }).scan()
        #expect(report.stats.spotlight == .used(hits: 1), "hidden and out-of-target hits are dropped")
        #expect(report.items(in: "large.").map(\.title) == ["backup.zip"])
        let facet = try #require(report.facets[archive.path])
        #expect(abs((facet.lastAccess ?? .distantPast).timeIntervalSince(lastUsed)) < 1)
        #expect(AccessAge.halfYear.matches(facet.lastAccess) && !AccessAge.halfYear.matches(ClutterTest.daysAgo(10)))

        let off = await ClutterTest.scanner(fx, spotlight: { _, _ in .unavailable("Spotlight is off") }).scan()
        #expect(off.stats.spotlight == .unavailable("Spotlight is off"))
        #expect(off.items(in: "large.").map(\.title) == ["backup.zip"], "the walk is the fallback")
    }

    @Test func scanIsReadOnly() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(300_000)
        try fx.file("~/Desktop/a.bin", contents: data)
        try fx.file("~/Desktop/b.bin", contents: data)
        try fx.file("~/Downloads/c.bin", contents: ClutterTest.random(1_100_000))
        try MyClutterImageTests.write(MyClutterImageTests.picture(width: 200, height: 150), to: fx.resolve("~/Pictures/p.png"))
        let before = try snapshot(fx.root)
        _ = await ClutterTest.scanner(fx).scan()
        let after = try snapshot(fx.root)
        let changed = after.keys.filter { after[$0] != before[$0] }.sorted()
        #expect(changed.isEmpty, "changed: \(changed.map { "\($0) \(before[$0] ?? []) → \(after[$0] ?? [])" })")
        #expect(after.count == before.count)
    }

    /// Path → (inode, mode, size, mtime, ctime) for every entry under `root`. ctime moves on any content, permission,
    /// xattr or rename change, so it catches every write. atime is deliberately left out: APFS bumps it on the first
    /// read after a write when atime < mtime (relatime), and the scanner has to read content to hash it. Whether that
    /// happened used to depend on whether the fixture's create and write landed on the same clock tick — a flake under load.
    private func snapshot(_ root: URL) throws -> [String: [Double]] {
        var result: [String: [Double]] = [:]
        let enumerator = FileManager.default.enumerator(atPath: root.path)
        while let relative = enumerator?.nextObject() as? String {
            var info = stat()
            #expect(lstat(root.appendingPathComponent(relative).path, &info) == 0, "lstat \(relative)")
            result[relative] = [Double(info.st_ino), Double(info.st_mode), Double(info.st_size),
                                Double(info.st_mtimespec.tv_sec), Double(info.st_mtimespec.tv_nsec),
                                Double(info.st_ctimespec.tv_sec), Double(info.st_ctimespec.tv_nsec)]
        }
        return result
    }
}
