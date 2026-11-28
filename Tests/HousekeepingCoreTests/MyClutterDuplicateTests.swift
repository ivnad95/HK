import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

@Suite("MyClutter duplicates")
struct MyClutterDuplicateTests {
    @Test func sameSizeDifferentContentIsNotADuplicate() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        try fx.file("~/Desktop/a.bin", contents: ClutterTest.random(200_000))
        try fx.file("~/Desktop/b.bin", contents: ClutterTest.random(200_000))
        let report = await ClutterTest.scanner(fx).scan()
        #expect(report.duplicateSets.isEmpty)
        #expect(report.stats.duplicateCandidates == 2)
    }

    @Test func sameHeadAndTailButDifferentMiddleIsNotADuplicate() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        var first = ClutterTest.random(400_000)
        var second = first
        second[200_000] ^= 0xFF // one byte in the middle, outside both 64 KB edges
        try fx.file("~/Desktop/a.bin", contents: first)
        try fx.file("~/Desktop/b.bin", contents: second)
        let report = await ClutterTest.scanner(fx).scan()
        #expect(report.duplicateSets.isEmpty)
        #expect(report.stats.fullHashed == 2, "head/tail matched, so both went to the full hash")
        first[0] ^= 0xFF
        #expect(first != second)
    }

    @Test func trueDuplicatesAreGroupedWithFullHash() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(300_000)
        for path in ["~/Desktop/report.pdf", "~/Downloads/report (1).pdf", "~/Projects/old/report.pdf"] {
            try fx.file(path, contents: data)
        }
        try fx.file("~/Desktop/other.pdf", contents: ClutterTest.random(300_000))
        let report = await ClutterTest.scanner(fx).scan()
        let sets = report.duplicateSets
        try #require(sets.count == 1)
        #expect(sets[0].members.count == 3)
        #expect(sets[0].category == "dupes.documents")
        #expect(report.stats.fullHashed == 3, "the odd one out is dropped after its head/tail hash")
        #expect(sets[0].reclaimable > 0)
    }

    @Test func smallFilesAreConfirmedByTheirPartialHash() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(100_000) // ≤ 128 KB: head + tail cover the whole file
        try fx.file("~/Desktop/a.txt", contents: data)
        try fx.file("~/Desktop/b.txt", contents: data)
        let report = await ClutterTest.scanner(fx).scan()
        #expect(report.duplicateSets.count == 1)
        #expect(report.stats.fullHashed == 0)
    }

    @Test func hardLinksAreNotDuplicates() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(150_000)
        let original = try fx.file("~/Desktop/clip.mov", contents: data)
        try fx.dir("~/Movies")
        try FileManager.default.linkItem(at: original, to: fx.resolve("~/Movies/clip-link.mov"))
        var report = await ClutterTest.scanner(fx).scan()
        #expect(report.duplicateSets.isEmpty, "two names for one file aren't copies")

        try fx.file("~/Downloads/clip copy.mov", contents: data)
        report = await ClutterTest.scanner(fx).scan()
        let sets = report.duplicateSets
        try #require(sets.count == 1)
        #expect(sets[0].members.count == 2, "the hard link counts once, plus the real copy")
    }

    @Test func keepsTheOldestCopyAndPreselectsTheRest() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(90_000)
        let newest = try fx.file("~/Desktop/plan.key", contents: data)
        let oldest = try fx.file("~/Downloads/plan.key", contents: data)
        let middle = try fx.file("~/Projects/plan.key", contents: data)
        try ClutterTest.setDates(newest, created: ClutterTest.daysAgo(2))
        try ClutterTest.setDates(oldest, created: ClutterTest.daysAgo(400))
        try ClutterTest.setDates(middle, created: ClutterTest.daysAgo(40))
        let report = await ClutterTest.scanner(fx).scan()
        let set = try #require(report.duplicateSets.first)
        #expect(set.keeper == oldest.path)
        let items = report.items(in: "dupes.")
        #expect(items.first { $0.id == oldest.path }?.selected == false)
        #expect(items.filter(\.selected).map(\.id).sorted() == [newest.path, middle.path].sorted())
        // Fresh filter data: the newest copy is two days old.
        #expect(set.newest > ClutterTest.daysAgo(3))
    }

    @Test func neverAutoSelectsInsidePicturesOrDocuments() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let photo = ClutterTest.random(80_000)
        let keptInDesktop = try fx.file("~/Desktop/beach.jpg", contents: photo)
        let inPictures = try fx.file("~/Pictures/Trips/beach.jpg", contents: photo)
        let inDocuments = try fx.file("~/Documents/beach.jpg", contents: photo)
        let inDownloads = try fx.file("~/Downloads/beach.jpg", contents: photo)
        try ClutterTest.setDates(keptInDesktop, created: ClutterTest.daysAgo(900))
        for (index, url) in [inPictures, inDocuments, inDownloads].enumerated() {
            try ClutterTest.setDates(url, created: ClutterTest.daysAgo(Double(10 + index)))
        }
        let report = await ClutterTest.scanner(fx).scan()
        let items = report.items(in: "dupes.")
        let selected = Set(items.filter(\.selected).map(\.id))
        #expect(selected == [inDownloads.path])
        #expect(report.duplicateSets.first?.keeper == keptInDesktop.path)

        // When the oldest copy lives in Pictures it's kept, and the Documents copy still isn't preselected.
        let fx2 = try Fixture()
        defer { fx2.remove() }
        let doc = ClutterTest.random(80_000)
        let pictures = try fx2.file("~/Pictures/scan.pdf", contents: doc)
        let documents = try fx2.file("~/Documents/scan.pdf", contents: doc)
        try ClutterTest.setDates(pictures, created: ClutterTest.daysAgo(100))
        try ClutterTest.setDates(documents, created: ClutterTest.daysAgo(5))
        let second = await ClutterTest.scanner(fx2).scan()
        #expect(second.duplicateSets.first?.keeper == pictures.path)
        #expect(second.items(in: "dupes.").allSatisfy { !$0.selected })
    }

    @Test func placeholdersAreListedButNeverOpened() throws {
        let fx = try Fixture()
        defer { fx.remove() }
        // Tests can't create real iCloud placeholders, so the walk's record is built by hand.
        // The placeholder points at a real file with identical bytes: reading it would group it.
        let data = ClutterTest.random(70_000)
        let a = try fx.file("~/Desktop/a.bin", contents: data)
        let b = try fx.file("~/Desktop/b.bin", contents: data)
        let cloud = try fx.file("~/Cloud/a.bin", contents: data)          // same name and size as a local file
        let unrelated = try fx.file("~/Cloud/other.bin", contents: data)  // same size only
        let recorder = PathRecorder()
        let finder = DuplicateFinder(minimumSize: 1, onRead: { recorder.add($0) })
        let outcome = finder.find(in: [
            ClutterTest.file(a.path, size: 70_000, inode: 1),
            ClutterTest.file(b.path, size: 70_000, inode: 2),
            ClutterTest.file(cloud.path, size: 70_000, dataless: true, inode: 3),
            ClutterTest.file(unrelated.path, size: 70_000, dataless: true, inode: 4),
        ])
        #expect(!recorder.paths.contains(cloud.path) && !recorder.paths.contains(unrelated.path))
        #expect(Set(recorder.paths) == [a.path, b.path])
        #expect(outcome.groups.count == 1 && outcome.groups[0].copies.count == 2)
        #expect(outcome.unchecked.map(\.path) == [cloud.path], "listed as a possible copy, never checked")
    }

    @Test func packagesAreNeverEntered() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(1_200_000)
        try fx.file("~/Desktop/engine.bin", contents: data)
        try fx.file("~/Applications/Racer.app/Contents/Resources/engine.bin", contents: data)
        try fx.file("~/Pictures/Photos Library.photoslibrary/originals/A/IMG_1.jpg", contents: data)
        try fx.file("~/Desktop/Notes.rtfd/TXT.rtf", contents: data)
        let recorder = PathRecorder()
        var scanner = ClutterTest.scanner(fx)
        scanner.onRead = { recorder.add($0) }
        let report = await scanner.scan()
        let packages = [".app/", ".photoslibrary/", ".rtfd/"]
        let allIDs = report.result.allItems.map(\.id) + report.sets.flatMap(\.members) + recorder.paths
        #expect(allIDs.allSatisfy { id in !packages.contains { id.contains($0) } })
        #expect(report.duplicateSets.isEmpty)
        // The packages themselves are single Large & Old items, measured as one unit.
        let units = report.items(in: "large.").filter(\.isDirectory)
        #expect(Set(units.map(\.title)) == ["Racer.app", "Photos Library.photoslibrary", "Notes.rtfd"])
        #expect(units.first { $0.title.hasSuffix(".photoslibrary") }?.canTrash == false, "the path guard protects Photos")
        #expect(units.allSatisfy { $0.allocatedSize >= 1_000_000 })
    }

    @Test func symlinksAreNeverFollowedOutOfTheTarget() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(90_000)
        try fx.file("~/Desktop/inside.bin", contents: data)
        try fx.file("/outside/copy.bin", contents: data)
        try fx.symlink("~/Desktop/link-to-outside", to: fx.resolve("/outside").path)
        try fx.symlink("~/Desktop/link-to-file.bin", to: fx.resolve("/outside/copy.bin").path)
        let report = await ClutterTest.scanner(fx).scan()
        #expect(report.duplicateSets.isEmpty)
        #expect(report.result.allItems.allSatisfy { $0.url.path.hasPrefix(fx.home.path) })
    }

    @Test func permissionDeniedIsCountedNotFatal() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(90_000)
        try fx.file("~/Desktop/a.bin", contents: data)
        try fx.file("~/Desktop/b.bin", contents: data)
        try fx.file("~/Private/secret.bin", contents: data)
        fx.lock(fx.resolve("~/Private"))
        let report = await ClutterTest.scanner(fx).scan()
        #expect(report.stats.unreadable >= 1)
        #expect(report.duplicateSets.first?.members.count == 2)

        // An unreadable target shows "needs access" instead of failing.
        let locked = try fx.dir("~/Locked")
        try fx.file("~/Locked/x.bin", contents: data)
        fx.lock(locked)
        let denied = await ClutterTest.scanner(fx, target: locked).scan()
        #expect(denied.result.categories.contains { $0.needsPermission == .fullDiskAccess })
        #expect(denied.result.allItems.isEmpty)
    }

    @Test func emptyFolderGivesAnEmptyReport() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let empty = try fx.dir("~/Empty")
        let report = await ClutterTest.scanner(fx, target: empty).scan()
        #expect(report.result.allItems.isEmpty)
        #expect(report.sets.isEmpty)
        #expect(!report.includesDownloads)
        let missing = await ClutterTest.scanner(fx, target: fx.resolve("~/Nope")).scan()
        #expect(missing.result.allItems.isEmpty && missing.result.categories.allSatisfy { $0.note != nil })
    }

    @Test func hiddenFolderAndLibraryAreSkippedUnlessChosen() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(90_000)
        try fx.file("~/.cache/blob.bin", contents: data)
        try fx.file("~/Library/Application Support/App/blob.bin", contents: data)
        try fx.file("~/Desktop/blob.bin", contents: data)
        let report = await ClutterTest.scanner(fx).scan()
        #expect(report.duplicateSets.isEmpty)
        // Choosing ~/Library explicitly scans it, but nothing there is ever preselected.
        try fx.file("~/Library/Application Support/Other/blob.bin", contents: data)
        let library = await ClutterTest.scanner(fx, target: fx.resolve("~/Library")).scan()
        #expect(library.duplicateSets.count == 1)
        #expect(library.items(in: "dupes.").allSatisfy { !$0.selected })
    }

    @Test func toolManagedFoldersAreSkippedAndCodeProjectsNeverPreselected() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(90_000)
        try fx.file("~/Developer/site/.git/HEAD", bytes: 20)
        let asset = try fx.file("~/Developer/site/assets/hero.png", contents: data)
        let published = try fx.file("~/Developer/site/public/hero.png", contents: data)
        try fx.file("~/Developer/site/node_modules/pkg/hero.png", contents: data)
        try fx.file("~/Developer/app/Pods/Lib/hero.png", contents: data)
        try ClutterTest.setDates(asset, created: ClutterTest.daysAgo(20))
        let report = await ClutterTest.scanner(fx).scan()
        let set = try #require(report.duplicateSets.first)
        #expect(report.duplicateSets.count == 1)
        #expect(set.members == [asset.path, published.path], "node_modules and Pods are never walked")
        #expect(report.items(in: "dupes.").allSatisfy { !$0.selected })
        #expect(report.facets[published.path]?.neverPreselected == "In a code project: never preselected")
    }

    @Test func ignoreListExcludesFolders() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(90_000)
        try fx.file("~/Desktop/a.bin", contents: data)
        let ignored = try fx.file("~/Archive/a.bin", contents: data)
        let rule = IgnoreRule(module: .myClutter, target: .pathPrefix(ignored.deletingLastPathComponent().path))
        let report = await ClutterTest.scanner(fx, ignore: [rule]).scan()
        #expect(report.duplicateSets.isEmpty)
    }

    @Test func trashLedgerRoundTripForADuplicate() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(90_000)
        let keep = try fx.file("~/Desktop/keep.bin", contents: data)
        let extra = try fx.file("~/Downloads/keep copy.bin", contents: data)
        try ClutterTest.setDates(keep, created: ClutterTest.daysAgo(30))
        let report = await ClutterTest.scanner(fx).scan()
        let item = try #require(report.items(in: "dupes.").first { $0.selected })
        #expect(item.id == extra.path)
        #expect(item.allowedRoot.path == fx.home.path)

        let trash = TrashService(roots: fx.roots)
        let outcome = trash.moveToTrash([TrashRequest(url: item.url, allowedRoot: item.allowedRoot)], module: .myClutter)
        #expect(outcome.moved.count == 1 && outcome.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: extra.path))
        #expect(FileManager.default.fileExists(atPath: keep.path))
        let undo = trash.undo(batch: outcome.batch)
        #expect(undo.restored.count == 1)
        #expect(try Data(contentsOf: extra) == data)

        // The target is the allowed root: anything outside it is refused by the guard.
        let outside = try fx.file("/elsewhere/file.bin", contents: data)
        let refused = trash.moveToTrash([TrashRequest(url: outside, allowedRoot: report.target)], module: .myClutter)
        #expect(refused.moved.isEmpty && refused.failures.count == 1)
    }
}
