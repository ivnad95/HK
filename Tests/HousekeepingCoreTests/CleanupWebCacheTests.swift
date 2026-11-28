import Foundation
import Testing
@testable import HousekeepingCore

/// M18 App Web Caches (Chrome-engine apps), Sandboxed App Caches and the open-owner rule, against fixture trees.
@Suite("CleanupWebCaches")
struct CleanupWebCacheTests {
    static let support = "~/Library/Application Support"
    static let codeID = "com.microsoft.VSCode"

    static func populate(_ fx: Fixture) throws {
        _ = try fx.plist("/Applications/Visual Studio Code.app/Contents/Info.plist", ["CFBundleIdentifier": codeID, "CFBundleName": "Code"])
        _ = try fx.plist("/Applications/Example.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.example.app", "CFBundleName": "Example"])
        let code = "\(support)/Code"
        try fx.file("\(code)/Network Persistent State", bytes: 100)
        try fx.file("\(code)/Cache/Cache_Data/f_0001", bytes: 30_000)
        try fx.file("\(code)/Code Cache/js/abc", bytes: 20_000)
        try fx.file("\(code)/GPUCache/index", bytes: 10_000)
        try fx.file("\(code)/CachedData/2d29876d567da1607532b23bbf2cd5ddbca496f0/chrome/x", bytes: 15_000)
        try fx.file("\(code)/User/settings.json", bytes: 500) // the app's own data: never listed
        // Lookalikes: a "cache" folder of saved prompts with no Chrome profile, and a profile whose Cache isn't Chrome's.
        try fx.file("\(support)/sh.voice.app/cache/one.prompt", bytes: 40_000)
        try fx.file("\(support)/Notes Plus/Local State", bytes: 100)
        try fx.file("\(support)/Notes Plus/Cache/my-note.txt", bytes: 40_000)
        // An AI app with an Electron partition.
        try fx.file("\(support)/Claude/Local State", bytes: 100)
        try fx.file("\(support)/Claude/Partitions/work/Network/Network Persistent State", bytes: 100)
        try fx.file("\(support)/Claude/Partitions/work/Cache/index", bytes: 12_000)
        // A linked app folder is never followed.
        try fx.file("/outside/Evil/Network Persistent State", bytes: 100)
        try fx.file("/outside/Evil/Cache/index", bytes: 900_000)
        try fx.symlink("\(support)/Evil", to: fx.resolve("/outside/Evil").path)
    }

    static func scan(_ fx: Fixture, options: CleanupOptions = CleanupOptions()) async -> ModuleResult {
        await CleanupScanner(roots: fx.roots, pathGuard: PathGuardTests.makeGuard(fx), options: options).scan()
    }

    static func category(_ result: ModuleResult, _ info: CategoryInfo) throws -> CategoryResult {
        try #require(result.categories.first { $0.id == info.id })
    }

    @Test func findsChromeCachesOnlyWhereBothChecksAgree() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let result = await Self.scan(fx)
        let web = try Self.category(result, CleanupCatalog.appWebCaches)
        #expect(Set(web.items.map(\.title)) == ["Code · Cache", "Code · Code Cache", "Code · GPUCache", "Code · CachedData"])
        #expect(web.items.allSatisfy { $0.ownerBundleID == Self.codeID && $0.risk == .safe && $0.selected })
        #expect(web.items.allSatisfy { $0.allowedRoot.lastPathComponent == "Code" && $0.quitOwnerFirst })
        #expect(result.allItems.allSatisfy { !$0.url.path.contains("sh.voice.app") && !$0.url.path.contains("Notes Plus") })
        #expect(result.allItems.allSatisfy { !$0.url.path.contains("Evil") && !$0.url.path.hasSuffix("/User") })
        let ai = try Self.category(result, CleanupCatalog.aiAppCaches)
        #expect(ai.items.map(\.title) == ["Claude · Cache"] && ai.items.first?.detail == "Partition work")
    }

    @Test func openOwnerIsNotTickedAndIsHeldBackBeforeMoving() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let result = await Self.scan(fx, options: CleanupOptions(openApps: ["COM.MICROSOFT.VSCODE"]))
        let web = try Self.category(result, CleanupCatalog.appWebCaches)
        #expect(web.items.allSatisfy { $0.risk == .review && !$0.selected && $0.canTrash })
        #expect(web.items.allSatisfy { $0.detail == "Code is open · quit it first" })

        let held = OpenOwners.heldBack(web.items, openApps: [Self.codeID])
        #expect(held.count == web.items.count && held.first?.reason.contains("Code was open") == true)
        #expect(OpenOwners.heldBack(web.items, openApps: []).isEmpty)
        #expect(OpenOwners.apps(of: web.items, openApps: [Self.codeID]).map(\.name) == ["Code"])
        // Items without the flag (package caches, logs) are never held back.
        var log = web.items[0]
        log.quitOwnerFirst = false
        #expect(OpenOwners.heldBack([log], openApps: [Self.codeID]).isEmpty)
    }

    @Test func containersAreNotReadWithoutFullDiskAccess() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Containers/com.example.app/Data/Library/Caches/blob", bytes: 20_000)
        let containers = fx.resolve("~/Library/Containers")
        fx.lock(containers) // proves nothing reads it: a listing attempt would report "denied" without the note
        let caches = try Self.category(await Self.scan(fx), CleanupCatalog.containerCaches)
        #expect(caches.needsPermission == .fullDiskAccess && caches.items.isEmpty)
        #expect(caches.note == "Not checked: other apps' containers need Full Disk Access.")
    }

    @Test func containerCachesWithFullDiskAccess() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        _ = try fx.plist("/Applications/Example.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.example.app", "CFBundleName": "Example"])
        try fx.file("~/Library/Containers/com.example.app/Data/Library/Caches/blob", bytes: 20_000)
        try fx.file("~/Library/Containers/com.example.app.Share/Data/Library/Caches/share.db", bytes: 5_000)
        try fx.file("~/Library/Containers/com.apple.Notes/Data/Library/Caches/n.db", bytes: 8_000)
        try fx.file("~/Library/Containers/com.example.app/Data/Library/Preferences/p.plist", bytes: 300) // not a cache
        try fx.file("~/Library/Group Containers/group.com.example.app/Library/Caches/g.bin", bytes: 7_000)
        try fx.file("~/Library/Group Containers/ABCDE12345.com.example.app/Library/Caches/t.bin", bytes: 6_000)
        try fx.file("/outside/x.bin", bytes: 300_000)
        try fx.dir("~/Library/Containers/com.evil.app/Data/Library")
        try fx.symlink("~/Library/Containers/com.evil.app/Data/Library/Caches", to: fx.resolve("/outside").path)

        let caches = try Self.category(await Self.scan(fx, options: CleanupOptions(fullDiskAccess: true)),
                                       CleanupCatalog.containerCaches)
        #expect(caches.needsPermission == nil)
        let names = Set(caches.items.map(\.url.lastPathComponent))
        #expect(names == ["blob", "share.db", "n.db", "g.bin", "t.bin"])
        #expect(caches.items.filter { $0.ownerName == "Example" }.count == 4)
        #expect(caches.items.first { $0.title == "n.db" }?.risk == .review) // Apple's own apps: review
        #expect(caches.items.first { $0.title == "blob" }?.risk == .safe)
        #expect(caches.totalSize < 200_000) // the linked Caches folder isn't followed
    }

    @Test func groupContainerOwnerKeys() {
        #expect(CleanupSources.groupOwnerKey("group.com.vendor.app") == "com.vendor.app")
        #expect(CleanupSources.groupOwnerKey("ABCDE12345.com.vendor") == "com.vendor")
        #expect(CleanupSources.groupOwnerKey("UBF8T346G9.Office") == "Office")
        #expect(CleanupSources.groupOwnerKey("com.vendor.shared") == "com.vendor.shared")
    }

    @Test func scanStaysReadOnly() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        try fx.file("~/Library/Containers/com.example.app/Data/Library/Caches/blob", bytes: 20_000)
        let before = try listing(fx.root)
        _ = await Self.scan(fx, options: CleanupOptions(fullDiskAccess: true, openApps: [Self.codeID]))
        #expect(try listing(fx.root) == before)
    }

    /// Every path with its size and modification time.
    func listing(_ root: URL) throws -> [String] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys))
        return try enumerator.compactMap { $0 as? URL }.map { url in
            let values = try url.resourceValues(forKeys: Set(keys))
            return "\(url.path)|\(values.fileSize ?? -1)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }.sorted()
    }
}

extension CleanupWebCacheTests {
    /// M19: a UUID-named container is attributed through macOS's metadata file, so an open owner holds its caches back.
    @Test func uuidNamedContainerUsesItsMetadataIdentifier() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        _ = try fx.plist("/Applications/Example.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.example.app", "CFBundleName": "Example"])
        let uuid = "6F1C2A90-1B2C-4D5E-8F90-AB12CD34EF56"
        _ = try fx.plist("~/Library/Containers/\(uuid)/.com.apple.containermanagerd.metadata.plist",
                         ["MCMMetadataIdentifier": "com.example.app"])
        try fx.file("~/Library/Containers/\(uuid)/Data/Library/Caches/c.bin", bytes: 9_000)
        let other = "0A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D" // no metadata: keeps its folder name
        try fx.file("~/Library/Containers/\(other)/Data/Library/Caches/d.bin", bytes: 9_000)
        let result = await Self.scan(fx, options: CleanupOptions(fullDiskAccess: true, openApps: ["com.example.app"]))
        let caches = try Self.category(result, CleanupCatalog.containerCaches)
        let item = try #require(caches.items.first { $0.url.lastPathComponent == "c.bin" })
        #expect(item.ownerName == "Example" && item.ownerBundleID == "com.example.app" && item.risk == .review)
        #expect(caches.items.first { $0.url.lastPathComponent == "d.bin" }?.ownerName == other)
    }

    /// Review fix: an owner the app index doesn't know (say an iOS app) is still matched by the metadata identifier,
    /// so its caches are held back while it's open, and a linked metadata file is never read.
    @Test func uuidContainerOfUnknownOpenAppIsHeldBack() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let uuid = "6F1C2A90-1B2C-4D5E-8F90-AB12CD34EF56"
        _ = try fx.plist("~/Library/Containers/\(uuid)/.com.apple.containermanagerd.metadata.plist",
                         ["MCMMetadataIdentifier": "com.vendor.iosapp"])
        try fx.file("~/Library/Containers/\(uuid)/Data/Library/Caches/c.bin", bytes: 9_000)
        let linked = "0A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D"
        _ = try fx.plist("/outside/meta.plist", ["MCMMetadataIdentifier": "com.vendor.iosapp"])
        try fx.file("~/Library/Containers/\(linked)/Data/Library/Caches/d.bin", bytes: 9_000)
        try fx.symlink("~/Library/Containers/\(linked)/.com.apple.containermanagerd.metadata.plist",
                       to: fx.resolve("/outside/meta.plist").path)
        let result = await Self.scan(fx, options: CleanupOptions(fullDiskAccess: true, openApps: ["com.vendor.iosapp"]))
        let caches = try Self.category(result, CleanupCatalog.containerCaches)
        let item = try #require(caches.items.first { $0.url.lastPathComponent == "c.bin" })
        #expect(item.ownerBundleID == "com.vendor.iosapp" && item.risk == .review && !item.selected)
        let viaLink = try #require(caches.items.first { $0.url.lastPathComponent == "d.bin" })
        #expect(viaLink.ownerBundleID == linked && viaLink.risk == .safe)
    }
}
