import Foundation
import Testing
@testable import HousekeepingCore

extension SpaceScanner {
    /// Names every file, so tests can find small fixture files by name.
    static var keepingAll: SpaceScanner {
        var scanner = SpaceScanner()
        scanner.minimumKeptFileSize = 0
        return scanner
    }
}

extension SpaceTree {
    /// Test helper: the node at a path relative to the scanned folder ("" = root).
    func node(_ relative: String) -> SpaceNode? {
        var id = SpaceTree.rootID
        for part in relative.split(separator: "/") {
            guard let child = children(of: id).first(where: { $0.name == part }) else { return nil }
            id = child.id
        }
        return self[id]
    }
}

@Suite("SpaceLens tree")
struct SpaceLensTreeTests {
    @Test func sizesRollUpToEveryAncestor() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/scan/a.bin", bytes: 10_000)
        try fx.file("/scan/sub/b.bin", bytes: 50_000)
        try fx.file("/scan/sub/deeper/c.bin", bytes: 120_000)
        try fx.dir("/scan/empty")
        let tree = SpaceScanner.keepingAll.scan(fx.resolve("/scan"))

        let measured = FileWalker().measure(fx.resolve("/scan"))
        #expect(tree.root.size == measured.allocated)
        #expect(tree.root.fileCount == 3)
        #expect(tree.stats.files == 3 && tree.stats.directories == 4)
        let sub = try #require(tree.node("sub"))
        let deeper = try #require(tree.node("sub/deeper"))
        let c = try #require(tree.node("sub/deeper/c.bin"))
        #expect(deeper.size == c.size && c.size >= 120_000)
        #expect(sub.size == deeper.size + (tree.node("sub/b.bin")?.size ?? -1))
        #expect(tree.root.size == tree.children(of: 0).reduce(0) { $0 + $1.size })
        #expect(tree.node("empty")?.size == 0)
        // Children are sorted largest first.
        #expect(tree.children(of: 0).map(\.name) == ["sub", "a.bin", "empty"])
        #expect(tree.url(of: c.id).path == fx.resolve("/scan/sub/deeper/c.bin").path)
        #expect(tree.ancestry(of: c.id) == [0, sub.id, deeper.id, c.id])
    }

    @Test func hardLinkIsCountedOnce() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let original = try fx.file("/scan/one/big.bin", bytes: 200_000)
        try fx.dir("/scan/two")
        try FileManager.default.linkItem(at: original, to: fx.resolve("/scan/two/same.bin"))
        let tree = SpaceScanner.keepingAll.scan(fx.resolve("/scan"))
        #expect(tree.root.fileCount == 1)
        #expect(tree.stats.hardLinkDuplicates == 1)
        #expect(tree.root.size >= 200_000 && tree.root.size < 400_000)
    }

    @Test func symlinksAreNotFollowed() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/outside/huge.bin", bytes: 1_000_000)
        try fx.file("/scan/real.bin", bytes: 1_000)
        try fx.symlink("/scan/link-to-dir", to: fx.resolve("/outside").path)
        try fx.symlink("/scan/link-to-file", to: fx.resolve("/outside/huge.bin").path)
        let tree = SpaceScanner.keepingAll.scan(fx.resolve("/scan"))
        #expect(tree.root.size < 100_000)
        #expect(tree.node("link-to-dir")?.kind == .file) // listed as a link entry, never entered
        #expect(tree.node("link-to-dir/huge.bin") == nil)
        #expect(tree.stats.directories == 1)
    }

    @Test func scanThroughSymlinkedRootStaysInside() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/real/data.bin", bytes: 30_000)
        let link = try fx.symlink("/alias", to: fx.resolve("/real").path)
        let tree = SpaceScanner.keepingAll.scan(link)
        #expect(tree.root.fileCount == 1)
        #expect(tree.rootURL.path == link.path) // node paths keep the chosen name
    }

    @Test func smallerFilesAreFolded() throws {
        let fx = try Fixture(); defer { fx.remove() }
        for index in 1...40 { try fx.file("/scan/f\(index).bin", bytes: index * 4096) }
        var scanner = SpaceScanner.keepingAll
        scanner.filesKeptPerFolder = 16
        let tree = scanner.scan(fx.resolve("/scan"))
        let children = tree.children(of: 0)
        #expect(children.filter { $0.kind == .file }.count == 16)
        let folded = try #require(children.first { $0.kind == .smallerFiles })
        #expect(folded.fileCount == 24)
        let kept = children.filter { $0.kind == .file }
        #expect(Set(kept.map(\.name)) == Set((25...40).map { "f\($0).bin" }))
        #expect(folded.size + kept.reduce(0) { $0 + $1.size } == tree.root.size)
        #expect(tree.root.fileCount == 40)
    }

    @Test func defaultsFoldFilesUnder32KiB() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/scan/big.bin", bytes: 200_000)
        for index in 1...3 { try fx.file("/scan/note\(index).txt", bytes: 2_000) }
        let tree = SpaceScanner().scan(fx.resolve("/scan"))
        #expect(tree.children(of: 0).map(\.kind) == [.file, .smallerFiles])
        #expect(tree.children(of: 0).last?.fileCount == 3)
        #expect(tree.root.fileCount == 4)
    }

    @Test func emptyAndMissingFolders() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let empty = SpaceScanner.keepingAll.scan(try fx.dir("/empty"))
        #expect(empty.root.size == 0 && empty.childIDs(of: 0).isEmpty && empty.stats.rootError == 0)
        #expect(empty.root.status == .complete)
        let missing = SpaceScanner.keepingAll.scan(fx.resolve("/nope"))
        #expect(missing.stats.rootError == ENOENT && missing.root.status == .unreadable)
        let file = SpaceScanner.keepingAll.scan(try fx.file("/plain.txt"))
        #expect(file.stats.rootError == ENOTDIR)
    }

    @Test func permissionDeniedFolderIsCountedNotThrown() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/scan/ok.bin", bytes: 8_000)
        try fx.file("/scan/locked/secret.bin", bytes: 8_000)
        fx.lock(fx.resolve("/scan/locked"))
        let tree = SpaceScanner.keepingAll.scan(fx.resolve("/scan"))
        let locked = try #require(tree.node("locked"))
        #expect(locked.status == .unreadable && locked.size == 0)
        #expect(tree.stats.unreadable == 1 && tree.stats.privacyDenied == 0)
        #expect(tree.stats.unreadableSamples.first?.hasSuffix("/scan/locked") == true)
        #expect(tree.root.incompleteCount == 1)
        #expect(tree.root.fileCount == 1)
    }

    /// EPERM means "Full Disk Access missing" only inside the home folder; elsewhere it's SIP or
    /// a system data vault. (chmod can't produce EPERM, so this exercises the record directly.)
    @Test func privacyDenialCountsOnlyInsideScope() {
        var stats = SpaceScanStats()
        var record = FolderRecord(id: 1)
        record.markUnreadable(EPERM, path: "/Users/me/Library/Mail", privacyScope: "/Users/me", stats: &stats)
        record.markUnreadable(EPERM, path: "/private/var/db/SystemKeys", privacyScope: "/Users/me", stats: &stats)
        record.markUnreadable(EACCES, path: "/Users/me/locked", privacyScope: "/Users/me", stats: &stats)
        #expect(stats.unreadable == 3)
        #expect(stats.privacyDenied == 1)
        #expect(stats.privacyDeniedSamples == ["/Users/me/Library/Mail"])
        #expect(stats.unreadableSamples.count == 3)
    }

    @Test func stoppingKeepsPartialResults() throws {
        let fx = try Fixture(); defer { fx.remove() }
        for folder in ["a", "b", "c"] {
            try fx.file("/scan/\(folder)/own.bin", bytes: 40_000)
            try fx.file("/scan/\(folder)/sub/deep.bin", bytes: 60_000)
        }
        let full = SpaceScanner.keepingAll.scan(fx.resolve("/scan"))
        let progress = ScanProgress()
        var scanner = SpaceScanner.keepingAll
        scanner.threadCount = 1
        scanner.willReadFolder = { path in if path.hasSuffix("/scan/b") { progress.cancel() } }
        let partial = scanner.scan(fx.resolve("/scan"), progress: progress)

        #expect(partial.stats.wasStopped)
        #expect(!full.stats.wasStopped)
        let notScanned = partial.ids.map { partial[$0] }.filter { $0.status == .notScanned }
        #expect(!notScanned.isEmpty)
        #expect(notScanned.allSatisfy { $0.size == 0 })
        #expect(partial.root.size > 0 && partial.root.size < full.root.size)
        #expect(partial.root.size == partial.children(of: 0).reduce(0) { $0 + $1.size })
        #expect(partial.root.incompleteCount == Int32(notScanned.count))
        // The folder being read when Stop arrived keeps its own files.
        #expect(partial.node("b/own.bin")?.size == full.node("b/own.bin")?.size)
    }

    @Test func scanIsReadOnly() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/scan/a/b/c.bin", bytes: 5_000)
        try fx.symlink("/scan/link", to: "/etc")
        let before = try snapshot(fx.resolve("/scan"))
        _ = SpaceScanner.keepingAll.scan(fx.resolve("/scan"))
        #expect(try snapshot(fx.resolve("/scan")) == before)
    }

    @Test func removingSubtractsFromAncestors() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/scan/keep.bin", bytes: 10_000)
        try fx.file("/scan/x/y/drop.bin", bytes: 90_000)
        let tree = SpaceScanner.keepingAll.scan(fx.resolve("/scan"))
        let y = try #require(tree.node("x/y"))
        let after = tree.removing([y.id])
        #expect(after.root.size == tree.root.size - y.size)
        #expect(after.node("x")?.size == 0)
        #expect(after.node("x/y") == nil)
        #expect(after.root.fileCount == 1)
        #expect(after.isGone(try #require(tree.node("x/y/drop.bin")).id))
        #expect(tree.node("x/y") != nil) // the original is untouched
        #expect(after.removing([0]).root.size == after.root.size) // root can't be removed
    }

    private func snapshot(_ url: URL) throws -> [String] {
        let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey])?
            .compactMap { $0 as? URL } ?? []
        return try items.map { item in
            let date = try item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return "\(item.path)|\(date?.timeIntervalSince1970 ?? 0)"
        }.sorted()
    }
}
