import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

@Suite("FileWalker")
struct FileWalkerTests {
    @Test func measuresAllocatedSizesRecursively() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/data/a.bin", bytes: 10_000)
        try fx.file("/data/sub/b.bin", bytes: 5_000)
        try fx.file("/data/sub/deeper/c.bin", bytes: 1)
        let totals = FileWalker().measure(fx.resolve("/data"))
        #expect(totals.files == 3)
        #expect(totals.logical == 15_001)
        #expect(totals.allocated >= totals.logical)
        #expect(totals.allocated % 4096 == 0)
        #expect(totals.directories == 3)
        #expect(totals.rootError == 0)
        #expect(totals.isDirectory)
    }

    @Test func emptyFolderIsZero() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let empty = try fx.dir("/empty")
        let totals = FileWalker().measure(empty)
        #expect(totals.files == 0 && totals.allocated == 0 && totals.rootError == 0)
    }

    @Test func singleFileRoot() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let file = try fx.file("/one.bin", bytes: 3_000)
        let totals = FileWalker().measure(file)
        #expect(totals.files == 1 && totals.logical == 3_000 && !totals.isDirectory)
    }

    @Test func missingRootReportsENOENT() throws {
        let fx = try Fixture(); defer { fx.remove() }
        #expect(FileWalker().measure(fx.resolve("/nope")).rootError == ENOENT)
    }

    @Test func symlinksAreNotFollowed() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/outside/big.bin", bytes: 1_000_000)
        try fx.dir("/scan")
        try fx.symlink("/scan/link-to-dir", to: fx.resolve("/outside").path)
        try fx.symlink("/scan/link-to-file", to: fx.resolve("/outside/big.bin").path)
        let totals = FileWalker().measure(fx.resolve("/scan"))
        #expect(totals.logical < 1_000) // only the two link entries themselves
        #expect(totals.files == 2)
    }

    @Test func symlinkedRootIsNotFollowed() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/outside/big.bin", bytes: 1_000_000)
        let link = try fx.symlink("/scan-link", to: fx.resolve("/outside").path)
        let totals = FileWalker().measure(link)
        #expect(totals.logical < 1_000)
        #expect(!totals.isDirectory)
    }

    @Test func hardLinksCountOnce() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let original = try fx.file("/h/a.bin", bytes: 50_000)
        try FileManager.default.linkItem(at: original, to: fx.resolve("/h/b.bin"))
        let totals = FileWalker().measure(fx.resolve("/h"))
        #expect(totals.files == 1)
        #expect(totals.logical == 50_000)
    }

    @Test func permissionDeniedSubfolderIsCountedNotFatal() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/p/ok.bin", bytes: 1_000)
        try fx.file("/p/locked/secret.bin", bytes: 1_000)
        fx.lock(fx.resolve("/p/locked"))
        let totals = FileWalker().measure(fx.resolve("/p"))
        #expect(totals.unreadable == 1)
        #expect(totals.files == 1)
        #expect(totals.rootError == 0)
    }

    @Test func permissionDeniedRootReportsError() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/locked/secret.bin", bytes: 1_000)
        fx.lock(fx.resolve("/locked"))
        let totals = FileWalker().measure(fx.resolve("/locked"))
        #expect(PathUtils.isPermissionError(totals.rootError))
    }

    @Test func multipleRootsMeasuredIndependently() throws {
        let fx = try Fixture(); defer { fx.remove() }
        for i in 0..<20 { try fx.file("/m/r\(i)/f.bin", bytes: 1_000 * (i + 1)) }
        try fx.file("/m/r3/x/y/z/deep.bin", bytes: 7)
        let urls = (0..<20).map { fx.resolve("/m/r\($0)") }
        let totals = FileWalker().measure(urls)
        for i in 0..<20 where i != 3 { #expect(totals[i].logical == Int64(1_000 * (i + 1))) }
        #expect(totals[3].logical == 4_007)
    }

    @Test func countOnlyBelowMatchedDirectories() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/mail/acct/INBOX.mbox/Messages/1.emlx", bytes: 9_000)
        try fx.file("/mail/acct/INBOX.mbox/Attachments/1/doc.pdf", bytes: 2_000)
        try fx.file("/mail/acct/Sent.mbox/Attachments/2/x/pic.jpg", bytes: 3_000)
        var walker = FileWalker()
        walker.countOnlyBelowMatches = true
        walker.directoryFilter = { name, _ in name == "Attachments" ? .descendCounting : .descend }
        let totals = walker.measure(fx.resolve("/mail/acct"))
        #expect(totals.logical == 5_000)
        #expect(totals.files == 2)
    }

    @Test func safetyDirectorySearchReportsIncompleteRoot() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let missing = fx.resolve("/does-not-exist")
        let result = FileWalker.searchDirectories(in: missing) { $0.hasSuffix(".photoslibrary") }
        if case .incomplete = result {} else { Issue.record("Missing roots must not be treated as safe") }
    }

    @Test func safetyDirectorySearchReportsUnreadableDescendant() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let root = try fx.dir("/check")
        let blocked = try fx.dir("/check/blocked")
        chmod(blocked.path, 0)
        defer { chmod(blocked.path, 0o755) }
        // A privileged test process may still be able to read mode-000 folders.
        if access(blocked.path, R_OK) != 0 {
            let result = FileWalker.searchDirectories(in: root) { $0.hasSuffix(".photoslibrary") }
            if case .incomplete = result {} else { Issue.record("Unreadable descendants must not be treated as safe") }
        }
    }

    @Test func containsDirectoryStopsEarly() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/pics/2024/Library.photoslibrary/database/x", bytes: 10)
        try fx.file("/docs/a.txt", bytes: 10)
        let isPhotos: @Sendable (String) -> Bool = { $0.lowercased().hasSuffix(".photoslibrary") }
        #expect(FileWalker.containsDirectory(in: fx.resolve("/pics"), where: isPhotos))
        #expect(!FileWalker.containsDirectory(in: fx.resolve("/docs"), where: isPhotos))
    }

    @Test func listingReportsNamesTypesAndErrors() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/l/file.txt", bytes: 10)
        try fx.dir("/l/folder")
        try fx.symlink("/l/link", to: "/etc")
        let entries = try DirectoryListing.list(fx.resolve("/l")).get().sorted { $0.name < $1.name }
        #expect(entries.map(\.name) == ["file.txt", "folder", "link"])
        #expect(entries.map(\.isDirectory) == [false, true, false])
        #expect(entries[2].isSymlink)
        if case .failure(let error) = DirectoryListing.list(fx.resolve("/missing")) {
            #expect(error.code == .ENOENT)
        } else {
            Issue.record("expected ENOENT")
        }
    }
}
