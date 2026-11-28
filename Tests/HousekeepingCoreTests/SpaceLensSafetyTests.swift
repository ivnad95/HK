import Foundation
import Testing
@testable import HousekeepingCore

@Suite("SpaceLens firmlinks")
struct SpaceLensFirmlinkTests {
    static let sample = """
    /AppleInternal\tAppleInternal
    /Applications\tApplications
    /Library\tLibrary
    /System/Library/Caches\tSystem/Library/Caches
    /Users\tUsers
    /Volumes\tVolumes
    /private\tprivate
    /usr/local\tusr/local
    not a firmlink line

    """

    @Test func parsesTheFirmlinkList() {
        let map = FirmlinkMap.parse(Self.sample)
        #expect(map.links.count == 8)
        #expect(map.links.contains(FirmlinkMap.Link(source: "/usr/local", target: "usr/local")))
        #expect(map.dataVolume == "/System/Volumes/Data")
    }

    @Test func dataVolumePathsMapToTheirFamiliarNames() {
        let map = FirmlinkMap.parse(Self.sample)
        #expect(map.canonical("/System/Volumes/Data/Users/me/Movies") == "/Users/me/Movies")
        #expect(map.canonical("/System/Volumes/Data/Users") == "/Users")
        #expect(map.canonical("/System/Volumes/Data/usr/local/bin") == "/usr/local/bin")
        #expect(map.canonical("/System/Volumes/Data/System/Library/Caches/x") == "/System/Library/Caches/x")
        // Not firmlinked: stays on the data volume.
        #expect(map.canonical("/System/Volumes/Data/.Spotlight-V100") == "/System/Volumes/Data/.Spotlight-V100")
        #expect(map.canonical("/System/Volumes/Data/UsersExtra") == "/System/Volumes/Data/UsersExtra")
        #expect(map.canonical("/Users/me") == "/Users/me")
    }

    @Test func walkFromStartupDiskSkipsTheDataVolume() {
        let map = FirmlinkMap.parse(Self.sample)
        #expect(map.exclusions(forWalkFrom: "/") == ["/System/Volumes/Data"])
        #expect(map.exclusions(forWalkFrom: "/System") == ["/System/Volumes/Data"]) // /System/Library/Caches
        #expect(map.exclusions(forWalkFrom: "/System/Volumes").isEmpty) // no second route from there
        #expect(map.exclusions(forWalkFrom: "/System/Volumes/Data").isEmpty)
        #expect(map.exclusions(forWalkFrom: "/Users/me").isEmpty)
        #expect(FirmlinkMap(links: []).exclusions(forWalkFrom: "/").isEmpty)
    }

    /// A fixture "startup disk" where the same content is reachable twice: through `/Users`
    /// and through `/System/Volumes/Data/Users`. It must be counted once.
    @Test func firmlinkedContentIsCountedOnce() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/Users/me/big.bin", bytes: 300_000)
        try fx.file("/System/Volumes/Data/Users/me/big.bin", bytes: 300_000)
        try fx.file("/Library/shared.bin", bytes: 20_000)
        let map = FirmlinkMap.parse(Self.sample).rebased(fx.roots)
        let rootPath = try #require(PathUtils.realPath(fx.root.path))
        var scanner = SpaceScanner.keepingAll
        scanner.excludedPaths = Set(map.exclusions(forWalkFrom: rootPath))
        let deduped = scanner.scan(fx.root)
        let naive = SpaceScanner.keepingAll.scan(fx.root)

        #expect(deduped.root.fileCount == 2)
        #expect(naive.root.fileCount == 3)
        #expect(deduped.node("System/Volumes/Data") == nil)
        #expect(deduped.stats.excludedPaths == [map.dataVolume])
        let users = try #require(deduped.node("Users"))
        let library = try #require(deduped.node("Library"))
        #expect(deduped.root.size == users.size + library.size)
        #expect(map.canonical(fx.resolve("/System/Volumes/Data/Users/me").path.replacingOccurrences(
            of: fx.root.path, with: rootPath)) == PathUtils.join(rootPath, "Users/me"))
    }

    @Test func chosenDataVolumeFolderIsShownByItsFamiliarPath() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/System/Volumes/Data/Users/me/x.bin")
        try fx.file("/Users/me/x.bin")
        let map = FirmlinkMap.parse(Self.sample).rebased(fx.roots)
        let target = try SpaceTargets.folder(fx.resolve("/System/Volumes/Data/Users/me"), roots: fx.roots, firmlinks: map).get()
        #expect(target.url.path == fx.resolve("/Users/me").path)
        #expect(throws: SpaceTargetError.self) {
            try SpaceTargets.folder(URL(fileURLWithPath: "/usr"), roots: fx.roots, firmlinks: map).get()
        }
    }
}

@Suite("SpaceLens protection")
struct SpaceLensProtectionTests {
    func policy(_ fx: Fixture) -> SpaceLensPolicy {
        SpaceLensPolicy(roots: fx.roots, pathGuard: PathGuardTests.makeGuard(fx))
    }

    @Test func deniedItemsAreNotSelectable() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Keychains/login.keychain-db")
        try fx.file("~/Library/Mobile Documents/com~apple~CloudDocs/doc.txt")
        try fx.file("~/Library/Messages/chat.db")
        try fx.file("~/Library/Mail/V10/account/INBOX.mbox/1.emlx")
        try fx.file("~/Library/Application Support/Housekeeping/trash-ledger.json")
        try fx.file("~/Library/Caches/com.example/blob", bytes: 4_000)
        try fx.file("~/Pictures/Photos Library.photoslibrary/database/Photos.sqlite")
        try fx.file("~/Pictures/Trips/beach.jpg")
        try fx.file("~/Media/Old Photos.photoslibrary/database/Photos.sqlite")
        try fx.file("~/Documents/report.pdf")
        try fx.file("~/Projects/old/a.bin", bytes: 9_000)
        try fx.file("~/Locked/inside.bin")
        try fx.file("~/.Trash/old.zip")
        try fx.file("/Volumes/Backup/.Spotlight-V100/store.db")
        fx.lock(fx.resolve("~/Locked"))
        let tree = SpaceScanner.keepingAll.scan(fx.home)
        let policy = policy(fx)
        func protection(_ path: String) throws -> SpaceLensPolicy.Protection? {
            policy.protection(of: try #require(tree.node(path), "missing \(path)").id, in: tree)
        }

        #expect(try protection("") == .scanRoot)
        for denied in ["Library/Keychains", "Library/Keychains/login.keychain-db", "Library/Mobile Documents",
                       "Library/Messages/chat.db", "Library/Mail/V10", "Library/Application Support/Housekeeping"] {
            guard case .guarded = try protection(denied) else {
                Issue.record("\(denied) should be refused by the path guard")
                continue
            }
        }
        #expect(try protection("Library") == .macOSFolder)
        #expect(try protection("Library/Caches") == .macOSFolder) // macOS-managed ~/Library folders
        #expect(try protection(".Trash") == .trash)
        #expect(try protection(".Trash/old.zip") == .trash)
        #expect(try protection("Documents") == .macOSFolder)
        #expect(try protection("Pictures") == .macOSFolder)
        #expect(try protection("Media") == .photosLibrary) // a library inside an ordinary folder
        #expect(try protection("Pictures/Photos Library.photoslibrary") == .photosLibrary)
        #expect(try protection("Locked") == .unreadable)
        // Selectable: ordinary folders and files, including inside standard folders.
        for allowed in ["Projects", "Projects/old", "Projects/old/a.bin", "Documents/report.pdf",
                        "Pictures/Trips", "Library/Caches/com.example"] {
            #expect(try protection(allowed) == nil, "\(allowed) should be selectable")
        }
        let volume = SpaceScanner.keepingAll.scan(fx.resolve("/Volumes/Backup"))
        #expect(volume.node(".Spotlight-V100").map { policy.protection(of: $0.id, in: volume) } == .systemArea)
        let folded = SpaceNode.Kind.smallerFiles
        #expect(tree.ids.map { tree[$0] }.filter { $0.kind == folded }.allSatisfy { policy.protection(of: $0.id, in: tree) == .groupedFiles })
    }

    /// Dataless placeholders can't be made in tests (they need a File Provider), so this feeds
    /// the builder a walk output where folder "b" skipped one, as the scanner would record it.
    @Test func foldersWithCloudOnlyItemsAreNotSelectable() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Cloud/a/b/local.bin")
        var output = WalkOutput()
        func entry(_ name: String) -> EntryRecord {
            let offset = UInt32(output.arena.count)
            output.arena.append(contentsOf: Array(name.utf8))
            return EntryRecord(nameOffset: offset, nameLength: UInt16(name.utf8.count), modified: 0, size: 0)
        }
        var root = FolderRecord(id: 0)
        root.subfolders = 1
        root.firstSubfolderID = 1
        root.entriesStart = output.entries.count
        output.entries.append(entry("a"))
        var a = FolderRecord(id: 1)
        a.subfolders = 1
        a.firstSubfolderID = 2
        a.entriesStart = output.entries.count
        output.entries.append(entry("b"))
        var b = FolderRecord(id: 2)
        b.hasCloudOnly = true
        b.entriesStart = output.entries.count
        output.folders = [root, a, b]
        let tree = SpaceTreeBuilder.build(rootURL: fx.resolve("~/Cloud"), rootName: "Cloud", rootModified: 0,
                                          outputs: [output], folderCount: 3, stats: SpaceScanStats())
        #expect(tree.node("a")?.containsCloudOnlyItems == true)
        #expect(tree.node("a/b")?.containsCloudOnlyItems == true)
        let policy = policy(fx)
        #expect(policy.protection(of: try #require(tree.node("a")).id, in: tree) == .cloudOnlyItems)
        #expect(policy.protection(of: try #require(tree.node("a/b")).id, in: tree) == .cloudOnlyItems)
    }

    @Test func startupDiskSystemAreasAreNotSelectable() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/System/Library/Kernels/kernel", bytes: 9_000)
        try fx.file("/usr/lib/libz.dylib")
        try fx.file("/Library/Caches/com.apple.x/c")
        try fx.file("/private/var/log/system.log")
        try fx.file("/opt/homebrew/bin/tool")
        try fx.file("/Applications/Tool.app/Contents/MacOS/Tool", bytes: 9_000)
        try fx.file("~/Downloads/installer.dmg")
        try fx.file("/Users/Shared/shared.txt")
        let tree = SpaceScanner.keepingAll.scan(fx.root)
        let policy = policy(fx)
        let home = String(fx.home.path.dropFirst(fx.root.path.count + 1))
        func protection(_ path: String) throws -> SpaceLensPolicy.Protection? {
            policy.protection(of: try #require(tree.node(path), "missing \(path)").id, in: tree)
        }
        for system in ["System", "System/Library", "usr/lib/libz.dylib", "Library", "Library/Caches/com.apple.x",
                       "private/var/log", "opt/homebrew"] {
            let protection = try protection(system)
            #expect(protection == .systemArea || protection.map { if case .guarded = $0 { true } else { false } } == true,
                    "\(system) should be protected")
        }
        #expect(try protection("Applications") == .macOSFolder)
        #expect(try protection("Users") == .macOSFolder)
        #expect(try protection("Users/Shared") == .macOSFolder)
        #expect(try protection(home) == .macOSFolder)
        #expect(try protection("Applications/Tool.app") == nil)
        #expect(try protection("Users/Shared/shared.txt") == nil)
        #expect(try protection(home + "/Downloads/installer.dmg") == nil)
    }

    @Test func selectionRefusesProtectedAndCoveredNodes() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Keychains/login.keychain-db")
        try fx.file("~/Projects/old/a.bin", bytes: 9_000)
        try fx.file("~/Projects/old/b.bin", bytes: 9_000)
        let tree = SpaceScanner.keepingAll.scan(fx.home)
        let policy = policy(fx)
        var selection = SpaceSelection()
        let keychain = try #require(tree.node("Library/Keychains"))
        do { let toggled = selection.toggle(keychain.id, in: tree, policy: policy); #expect(!toggled) }
        do { let toggled = selection.toggle(0, in: tree, policy: policy); #expect(!toggled) }
        #expect(selection.isEmpty)

        let a = try #require(tree.node("Projects/old/a.bin"))
        let old = try #require(tree.node("Projects/old"))
        do { let toggled = selection.toggle(a.id, in: tree, policy: policy); #expect(toggled) }
        do { let toggled = selection.toggle(old.id, in: tree, policy: policy); #expect(toggled) } // replaces the file inside it
        #expect(selection.ids == [old.id])
        #expect(selection.covers(a.id, in: tree))
        do { let toggled = selection.toggle(a.id, in: tree, policy: policy); #expect(!toggled) } // already covered by its folder
        #expect(selection.totalSize(in: tree) == old.size)
        do { let toggled = selection.toggle(old.id, in: tree, policy: policy); #expect(toggled) }
        #expect(selection.isEmpty)
    }
}

/// Moves fixture files into the real Trash and always puts them back with Undo.
@Suite("SpaceLens actions", .serialized)
struct SpaceLensActionTests {
    @Test func reviewTrashUndoRoundTrip() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Projects/old-build/obj/a.o", bytes: 30_000)
        try fx.file("~/Projects/old-build/obj/b.o", bytes: 20_000)
        try fx.file("~/Projects/keep/main.swift", bytes: 2_000)
        let clip = try fx.file("~/Movies/clip.mov", bytes: 100_000)
        try fx.file("~/Library/Keychains/login.keychain-db")
        let service = TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                                   ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")))
        let policy = SpaceLensPolicy(roots: fx.roots, pathGuard: service.pathGuard)
        let tree = SpaceScanner.keepingAll.scan(fx.home)

        var selection = SpaceSelection()
        let build = try #require(tree.node("Projects/old-build"))
        let movie = try #require(tree.node("Movies/clip.mov"))
        do { let toggled = selection.toggle(build.id, in: tree, policy: policy); #expect(toggled) }
        do { let toggled = selection.toggle(movie.id, in: tree, policy: policy); #expect(toggled) }
        do { let toggled = selection.toggle(try #require(tree.node("Library/Keychains")).id, in: tree, policy: policy); #expect(!toggled) }
        // Review shows count + size.
        #expect(selection.nodes(in: tree).count == 2)
        #expect(selection.totalSize(in: tree) == build.size + movie.size)

        let result = SpaceLensActions.trash(selection, in: tree, policy: policy, service: service)
        #expect(result.outcome.failures.isEmpty)
        #expect(result.outcome.moved.count == 2)
        #expect(result.movedIDs == [build.id, movie.id])
        #expect(result.outcome.moved.allSatisfy { $0.module == .spaceLens && $0.allowedRoot == fx.home.path })
        #expect(!FileManager.default.fileExists(atPath: clip.path))
        #expect(!FileManager.default.fileExists(atPath: fx.resolve("~/Projects/old-build").path))
        #expect(result.after.root.size == tree.root.size - build.size - movie.size)
        #expect(result.after.node("Projects/old-build") == nil)
        #expect(result.after.node("Projects/keep/main.swift") != nil)
        #expect(FileManager.default.fileExists(atPath: fx.resolve("~/Library/Keychains/login.keychain-db").path))

        let (undo, restoredTree) = SpaceLensActions.undo(result, service: service)
        #expect(undo.failures.isEmpty && undo.restored.count == 2)
        #expect(try Data(contentsOf: clip).count == 100_000)
        #expect(FileManager.default.fileExists(atPath: fx.resolve("~/Projects/old-build/obj/a.o").path))
        #expect(restoredTree.root.size == tree.root.size)
        #expect(restoredTree.node("Projects/old-build")?.size == build.size)
        #expect(service.ledger.all.isEmpty)
    }

    @Test func protectedNodesNeverReachTheTrash() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Projects/a.bin", bytes: 5_000)
        let service = TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                                   ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")))
        let policy = SpaceLensPolicy(roots: fx.roots, pathGuard: service.pathGuard)
        let tree = SpaceScanner.keepingAll.scan(fx.home)
        var selection = SpaceSelection()
        let projects = try #require(tree.node("Projects"))
        do { let toggled = selection.toggle(projects.id, in: tree, policy: policy); #expect(toggled) }
        // The folder becomes protected after it was selected (here: an unreadable folder appears
        // in a re-scan); acting on the re-scanned tree refuses it.
        try fx.file("~/Projects/locked/x.bin")
        fx.lock(fx.resolve("~/Projects/locked"))
        let rescanned = SpaceScanner.keepingAll.scan(fx.home)
        let staleID = try #require(rescanned.node("Projects")).id
        var stale = SpaceSelection()
        _ = stale.toggle(staleID, in: tree, policy: policy) // selected against the old tree
        let result = SpaceLensActions.trash(stale, in: rescanned, policy: policy, service: service)
        #expect(result.outcome.moved.isEmpty)
        #expect(result.refused == [staleID])
        #expect(FileManager.default.fileExists(atPath: fx.resolve("~/Projects/a.bin").path))
    }
}
