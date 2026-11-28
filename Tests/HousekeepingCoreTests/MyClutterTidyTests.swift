import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// M24b: empty folders and zero-byte files, listed for review and never preselected.
@Suite("MyClutter tidy lens")
struct MyClutterTidyTests {
    static func age(_ fx: Fixture, _ paths: [String], days: Double) throws {
        for path in paths { try ClutterTest.setDates(fx.resolve(path), created: ClutterTest.daysAgo(days)) }
    }

    @Test func topMostEmptyFoldersAndZeroByteFilesAreListed() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        try fx.dir("~/Desktop/Old")
        try fx.dir("~/Desktop/Nest/A/B")
        try fx.file("~/Desktop/Finder/.DS_Store", bytes: 10)
        try fx.file("~/Desktop/Dot/.hidden", bytes: 10)
        try fx.dir("~/Desktop/Fresh")
        try fx.file("~/Desktop/Mixed/note.txt", bytes: 10)
        try fx.dir("~/Desktop/Mixed/Sub")
        try fx.symlink("~/Desktop/Linked/link", to: "/nowhere")
        try fx.dir("~/Desktop/Pack.app")
        let locked = try fx.dir("~/Desktop/Outer/Locked")
        try fx.dir("~/Library/Caches/Empty")
        try fx.file("~/Desktop/empty.txt", bytes: 0)
        try fx.file("~/Desktop/.hidden-empty", bytes: 0)
        try fx.dir("~/Documents/proj/.git")
        try fx.file("~/Documents/proj/__init__.py", bytes: 0)
        try fx.dir("~/Documents/proj/build")
        try Self.age(fx, ["~/Desktop/Old", "~/Desktop/Nest", "~/Desktop/Nest/A", "~/Desktop/Nest/A/B", "~/Desktop/Finder",
                          "~/Desktop/Dot", "~/Desktop/Mixed/Sub", "~/Desktop/Linked", "~/Desktop/Pack.app",
                          "~/Desktop/Outer", "~/Library/Caches/Empty", "~/Documents/proj/build"], days: 30)
        fx.lock(locked)

        let report = await ClutterTest.scanner(fx).scan()
        let folders = report.items(in: "tidy.folders")
        #expect(Set(folders.map(\.title)) == ["Old", "Nest", "Finder", "Sub"])
        #expect(folders.allSatisfy { $0.isDirectory && $0.canTrash && !$0.selected && $0.risk == .review })
        let files = report.items(in: "tidy.files")
        #expect(files.map(\.title) == ["empty.txt"])
        #expect(files.allSatisfy { !$0.isDirectory && $0.canTrash && !$0.selected && $0.allocatedSize == 0 })
        #expect(ClutterCatalog.lenses.contains { $0.id == ClutterCatalog.tidy.id })
        #expect(report.result.categories.filter { $0.info.group.id == ClutterCatalog.tidy.id }.allSatisfy { $0.info.actionable })
    }

    @Test func nothingUnderLibraryOrICloudEvenWhenTargeted() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let cloud = try fx.dir("~/Library/Mobile Documents/com~apple~CloudDocs")
        try fx.dir("~/Library/Mobile Documents/com~apple~CloudDocs/Empty")
        try fx.file("~/Library/Mobile Documents/com~apple~CloudDocs/empty.txt", bytes: 0)
        try Self.age(fx, ["~/Library/Mobile Documents/com~apple~CloudDocs/Empty"], days: 30)
        let report = await ClutterTest.scanner(fx, target: cloud).scan()
        #expect(report.items(in: "tidy.").isEmpty)
    }

    @Test func emptinessResolvesBottomUpToTheTopMostFolder() {
        let old = Int(ClutterTest.daysAgo(30).timeIntervalSince1970)
        let young = Int(Date().timeIntervalSince1970)
        func facts(_ path: String, children: Int, modified: Int = old) -> FolderFacts {
            FolderFacts(path: path, childDirectories: children, modified: modified)
        }
        // /r/a holds only /r/a/b (empty) and /r/a/c (empty): a is the top-most empty folder.
        // /r/d holds /r/d/e (empty) and /r/d/f (not recorded: it holds a file): only e is listed.
        // /r/g is empty but young; /r/h/i is empty and old below a young empty parent: neither is listed.
        let all = [facts("/r/a", children: 2), facts("/r/a/b", children: 0), facts("/r/a/c", children: 0),
                   facts("/r/d", children: 2), facts("/r/d/e", children: 0),
                   facts("/r/g", children: 0, modified: young),
                   facts("/r/h", children: 1, modified: young), facts("/r/h/i", children: 0)]
        let empty = EmptyFolders.topMost(all, root: "/r", now: Date())
        #expect(empty.map(\.path) == ["/r/a", "/r/d/e"])
        #expect(EmptyFolders.topMost([facts("/r", children: 0)], root: "/r", now: Date()).isEmpty, "the target itself is never listed")
    }
}

extension MyClutterTidyTests {
    /// M24b review: a nest whose inner folder was emptied yesterday is young, however old the outer folder's date.
    @Test func theYoungestChangeInANestCountsForTheAgeRule() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let old = Int(now.timeIntervalSince1970) - 40 * 86_400
        let fresh = Int(now.timeIntervalSince1970) - 86_400
        func facts(_ young: Bool) -> [FolderFacts] {
            [FolderFacts(path: "/t/Project", childDirectories: 1, modified: old),
             FolderFacts(path: "/t/Project/tmp", childDirectories: 0, modified: young ? fresh : old)]
        }
        #expect(EmptyFolders.topMost(facts(true), root: "/t", now: now).isEmpty)
        #expect(EmptyFolders.topMost(facts(false), root: "/t", now: now).map(\.path) == ["/t/Project"])
    }
}
