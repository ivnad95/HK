import Foundation
import Testing
@testable import HousekeepingCore

@Suite("CleanupScanner")
struct CleanupScannerTests {
    /// A fixture home with something for every category.
    static func populate(_ fx: Fixture) throws {
        _ = try fx.plist("/Applications/Example.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.example.app", "CFBundleName": "Example"])
        try fx.file("/Applications/Example.app/Contents/MacOS/Example", bytes: 10)
        try fx.file("~/Library/Caches/com.example.app/data.bin", bytes: 50_000)
        try fx.file("~/Library/Caches/com.example.app.helper/x.bin", bytes: 10_000)
        try fx.file("~/Library/Caches/com.apple.Safari/cache.db", bytes: 20_000)
        try fx.dir("~/Library/Caches/EmptyFolder")
        try fx.file("~/Library/Caches/app.housekeeping.mac/own.db", bytes: 5_000)
        try fx.file("/outside/huge.bin", bytes: 2_000_000)
        try fx.symlink("~/Library/Caches/escape", to: fx.resolve("/outside").path)
        try fx.file("~/Library/Logs/Example/run.log", bytes: 8_000)
        _ = try fx.plist("~/Library/Preferences/com.example.app.plist", ["ok": true])
        try fx.file("~/Library/Preferences/com.broken.app.plist", contents: Data("<plist><dict><key>".utf8))
        try fx.file("~/Library/Preferences/com.apple.broken.plist", contents: Data("garbage".utf8))
        try fx.file("~/Library/Preferences/empty.plist", contents: Data())
        _ = try fx.plist("~/Library/LaunchAgents/com.gone.agent.plist",
                         ["Label": "com.gone.agent", "Program": "/Applications/Gone.app/Contents/MacOS/gone"])
        _ = try fx.plist("~/Library/LaunchAgents/com.ok.agent.plist",
                         ["Label": "com.ok.agent", "ProgramArguments": ["/Applications/Example.app/Contents/MacOS/Example", "-x"]])
        _ = try fx.plist("~/Library/LaunchAgents/com.ext.agent.plist",
                         ["Label": "com.ext.agent", "Program": "/Volumes/Ext/bin/tool"])
        _ = try fx.plist("~/Library/LaunchAgents/com.script.agent.plist",
                         ["Label": "com.script.agent", "ProgramArguments": ["/opt/homebrew/bin/python3", "watch.py"]])
        try fx.dir("/opt/homebrew/bin")
        try fx.symlink("/opt/homebrew/bin/python3", to: "../Cellar/python/3.99/bin/python3") // dangling
        try fx.file("/System/Volumes/Data/.DocumentRevisions-V100/store.db", bytes: 4_000)
        _ = try fx.plist("/Library/LaunchDaemons/com.gone.daemon.plist",
                         ["Label": "com.gone.daemon", "Program": "/usr/local/libexec/gone"])
        _ = try fx.plist("~/Library/Application Support/MobileSync/Backup/abc123/Info.plist", ["Device Name": "Test iPhone"])
        try fx.file("~/Library/Application Support/MobileSync/Backup/abc123/Manifest.db", bytes: 30_000)
        try fx.file("~/Library/Mail/V10/ACCOUNT-123456/INBOX.mbox/D/Data/1/Attachments/9/2/a.pdf", bytes: 3_000)
        try fx.file("~/Library/Mail/V10/ACCOUNT-123456/INBOX.mbox/D/Data/1/Messages/9.emlx", bytes: 40_000)
        try fx.file("~/Library/Mail/V10/MailData/Envelope Index", bytes: 1_000)
        try fx.file("~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/X1/a.pdf", bytes: 4_000)
        try fx.file("~/.Trash/old.zip", bytes: 9_000)
        try fx.file("~/.ollama/models/blobs/sha256-1", bytes: 100_000)
        try fx.file("~/.cache/huggingface/hub/models--org--tiny/blob", bytes: 60_000)
        try fx.file("~/Library/Application Support/Claude/Cache/Cache_Data/f_0001", bytes: 7_000)
        try fx.file("~/Library/Application Support/Claude/Network Persistent State", bytes: 200)
        try fx.file("/Library/Caches/com.apple.iconservices/store", bytes: 6_000)
        try fx.file("/private/var/log/system.log", bytes: 2_000)
        try fx.file("/Users/Deleted Users/olduser.dmg", bytes: 12_000)
    }

    static func scan(_ fx: Fixture, ignore: [IgnoreRule] = []) async -> ModuleResult {
        await CleanupScanner(roots: fx.roots, ignore: ignore, pathGuard: PathGuardTests.makeGuard(fx)).scan()
    }

    func category(_ result: ModuleResult, _ info: CategoryInfo) throws -> CategoryResult {
        try #require(result.categories.first { $0.id == info.id })
    }

    func item(_ category: CategoryResult, _ name: String) -> ScanItem? {
        category.items.first { $0.url.lastPathComponent == name }
    }

    @Test func classifiesEveryCategory() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let result = await Self.scan(fx)
        #expect(result.categories.count == CleanupCatalog.all.count)

        let caches = try category(result, CleanupCatalog.userCaches)
        let example = try #require(item(caches, "com.example.app"))
        #expect(example.ownerName == "Example" && example.risk == .safe && example.canTrash && example.selected)
        #expect(example.allocatedSize >= 50_000)
        #expect(item(caches, "com.example.app.helper")?.ownerName == "Example")
        let safari = try #require(item(caches, "com.apple.Safari"))
        #expect(safari.risk == .review && !safari.selected && safari.ownerName == AppIndex.macOSOwner)
        #expect(item(caches, "EmptyFolder") == nil)
        #expect(item(caches, "app.housekeeping.mac")?.canTrash == false)
        // The link takes no space and its 2 MB target outside the root is never counted.
        #expect(item(caches, "escape") == nil)
        #expect(caches.totalSize < 1_000_000)

        #expect(try category(result, CleanupCatalog.userLogs).items.map(\.title) == ["Example"])

        let prefs = try category(result, CleanupCatalog.brokenPreferences)
        #expect(Set(prefs.items.map(\.title)) == ["com.broken.app.plist", "com.apple.broken.plist", "empty.plist"])
        #expect(item(prefs, "com.apple.broken.plist")?.risk == .review)
        #expect(item(prefs, "empty.plist")?.detail == "Empty file")

        let launch = try category(result, CleanupCatalog.brokenLaunchItems)
        #expect(Set(launch.items.map(\.title)) == ["com.gone.agent", "com.ext.agent", "com.script.agent", "com.gone.daemon"])
        #expect(item(launch, "com.gone.agent.plist")?.canTrash == true)
        #expect(item(launch, "com.gone.agent.plist")?.risk == .safe) // its app was removed
        #expect(item(launch, "com.script.agent.plist")?.risk == .review) // dangling package-manager link
        #expect(item(launch, "com.ext.agent.plist")?.risk == .review)
        #expect(item(launch, "com.gone.daemon.plist")?.canTrash == false)

        let backups = try category(result, CleanupCatalog.iosBackups)
        #expect(backups.items.first?.title == "Test iPhone" && backups.items.first?.risk == .review)

        let mail = try category(result, CleanupCatalog.mailAttachments)
        let account = try #require(mail.items.first)
        #expect(mail.items.count == 1 && !account.canTrash)
        #expect(account.logicalSize == 3_000) // attachments only, not the message
        let downloads = try category(result, CleanupCatalog.mailDownloads)
        #expect(downloads.items.first?.canTrash == true && downloads.items.first?.risk == .review)

        let trash = try category(result, CleanupCatalog.trashBins)
        #expect(trash.items.map(\.title) == ["Home \(TrashWording.name)"] && trash.items[0].canTrash == false)

        let models = try category(result, CleanupCatalog.aiModels)
        #expect(Set(models.items.map(\.title)) == ["Ollama", "models--org--tiny"])
        #expect(models.items.allSatisfy { $0.risk == .review && $0.canTrash })
        #expect(try category(result, CleanupCatalog.aiAppCaches).items.map(\.ownerName) == ["Claude"])

        for info in [CleanupCatalog.systemCaches, CleanupCatalog.systemLogs, CleanupCatalog.deletedUsers,
                     CleanupCatalog.documentVersions] {
            let listOnly = try category(result, info)
            #expect(listOnly.items.count == 1, "\(info.id)")
            #expect(listOnly.items.allSatisfy { !$0.canTrash && !$0.selected }, "\(info.id)")
        }
    }

    @Test func scanIsReadOnly() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let before = try snapshot(fx.root)
        _ = await Self.scan(fx)
        #expect(try snapshot(fx.root) == before)
    }

    @Test func ignoreListExcludesPathsAndOwners() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let rules = [
            IgnoreRule(module: .cleanup, target: .itemID("com.example.app")),
            IgnoreRule(module: .cleanup, target: .pathPrefix(fx.resolve("~/.ollama").path)),
            IgnoreRule(module: .spaceLens, target: .pathPrefix(fx.resolve("~/Library/Caches/com.apple.Safari").path)),
        ]
        let result = await Self.scan(fx, ignore: rules)
        let caches = try category(result, CleanupCatalog.userCaches)
        #expect(item(caches, "com.example.app") == nil)
        #expect(item(caches, "com.example.app.helper") == nil) // same owner bundle ID
        #expect(item(caches, "com.apple.Safari") != nil) // its rule belongs to another module
        #expect(try category(result, CleanupCatalog.aiModels).items.map(\.title) == ["models--org--tiny"])
        #expect(try category(result, CleanupCatalog.userLogs).items.isEmpty) // "Example" logs share the owner
    }

    @Test func permissionDeniedMarksCategoryInsteadOfFailing() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        fx.lock(fx.resolve("~/Library/Mail"))
        fx.lock(fx.resolve("~/Library/Caches"))
        fx.lock(fx.resolve("~/.Trash"))
        let result = await Self.scan(fx)
        #expect(try category(result, CleanupCatalog.mailAttachments).needsPermission == .fullDiskAccess)
        let caches = try category(result, CleanupCatalog.userCaches)
        #expect(caches.needsPermission == .fullDiskAccess && caches.items.isEmpty)
        #expect(try category(result, CleanupCatalog.trashBins).needsPermission == .fullDiskAccess)
        #expect(try category(result, CleanupCatalog.userLogs).items.count == 1) // others unaffected
    }

    @Test func emptyHomeYieldsEmptyCategories() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("~")
        let result = await Self.scan(fx)
        #expect(result.totalSize == 0)
        #expect(result.categories.allSatisfy { $0.items.isEmpty && $0.needsPermission == nil })
    }

    @Test func cancelledScanIsFlagged() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let progress = ScanProgress()
        progress.cancel()
        let result = await CleanupScanner(roots: fx.roots, pathGuard: PathGuardTests.makeGuard(fx)).scan(progress: progress)
        #expect(result.wasCancelled)
    }

    @Test func ownerLookupByPrefixAndName() {
        let index = AppIndex(apps: [InstalledApp(name: "Example", bundleID: "com.Example.App", url: URL(fileURLWithPath: "/A.app"))])
        #expect(index.owner(forFolderName: "com.example.app")?.name == "Example")
        #expect(index.owner(forFolderName: "com.example.app.ShipIt")?.name == "Example")
        #expect(index.owner(forFolderName: "com.example.app.plist")?.name == "Example")
        #expect(index.owner(forFolderName: "Example")?.name == "Example")
        #expect(index.owner(forFolderName: "com.apple.nsurlsessiond")?.name == AppIndex.macOSOwner)
        #expect(index.owner(forFolderName: "Homebrew") == nil)
    }

    /// Every path with its size and modification time.
    func snapshot(_ root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [])
        while let url = enumerator?.nextObject() as? URL {
            let values = try? url.resourceValues(forKeys: Set(keys))
            result[url.path] = "\(values?.fileSize ?? -1)@\(values?.contentModificationDate?.timeIntervalSince1970 ?? -1)"
        }
        return result
    }
}

@Suite("Settings")
struct SettingsTests {
    @Test func settingsAndHistoryRoundTrip() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let store = SettingsStore(roots: fx.roots)
        store.update { $0.ignoreRules.append(IgnoreRule(module: .cleanup, target: .pathPrefix("/x"))) }
        #expect(SettingsStore(roots: fx.roots).settings.ignoreRules.count == 1)
        let history = HistoryStore(roots: fx.roots)
        history.append(HistoryEntry(module: .cleanup, action: "Moved to Trash", count: 3, bytes: 1_000))
        #expect(HistoryStore(roots: fx.roots).all.map(\.count) == [3])
    }

    /// M22 D11: an action that did nothing (all held back, a second Undo, a stopped uninstall) leaves no line.
    @Test func historySkipsActionsThatDidNothing() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let history = HistoryStore(roots: fx.roots)
        history.append(HistoryEntry(module: .cleanup, action: "Moved to Trash", count: 0, bytes: 0, batch: UUID()))
        history.append(HistoryEntry(module: .cleanup, action: "Put back from Trash", count: 0, bytes: 0, restoredBatch: UUID()))
        #expect(history.all.isEmpty)
        #expect(HistoryStore(roots: fx.roots).all.isEmpty)
    }

    @Test func ignoreRuleMatching() {
        let rule = IgnoreRule(module: .cleanup, target: .pathPrefix("/a/b"))
        #expect(rule.matches(module: .cleanup, path: "/a/b/c", ownerBundleID: nil))
        #expect(rule.matches(module: .cleanup, path: "/A/B", ownerBundleID: nil))
        #expect(!rule.matches(module: .cleanup, path: "/a/bc", ownerBundleID: nil))
        #expect(!rule.matches(module: .myClutter, path: "/a/b/c", ownerBundleID: nil))
    }

    @Test func rootsMapping() {
        let roots = Roots(fixture: URL(fileURLWithPath: "/tmp/fx"))
        #expect(roots.path("/Library/Caches").path == "/tmp/fx/Library/Caches")
        #expect(roots.home.path.hasPrefix("/tmp/fx/Users/"))
        #expect(Roots.fromEnvironment(["HK_ROOT": "/tmp/fx"]) == roots)
        #expect(Roots.fromEnvironment([:]) == .system)
        #expect(PathUtils.normalize("/private/var//x/./y/../z/") == "/private/var/x/z")
    }
}

@Suite("M6 settings")
struct CompanionSettingsTests {
    @Test func oldSettingsFilesDecodeWithDefaults() throws {
        let old = Data(#"{"ignoreRules":[],"reduceMotion":true,"playSounds":true}"#.utf8)
        let settings = try JSONFile.decoder.decode(AppSettings.self, from: old)
        #expect(settings.reduceMotion)
        #expect(settings.smartCareParts == Set(SmartCarePart.allCases))
        #expect(settings.notifications == NotificationSettings() && !settings.notifications.lowDiskSpace)
        #expect(settings.menuBar.showMenuBarExtra && settings.showDockIcon && settings.lastSmartCare == nil)
    }

    @Test func historyEntryWithoutBatchStillDecodes() throws {
        let old = Data(#"[{"id":"0B166873-3779-47FC-A178-8F86CB43048E","date":"2026-10-17T20:47:18Z","module":"cleanup","action":"Moved to Trash","count":3,"bytes":10}]"#.utf8)
        let entries = try JSONFile.decoder.decode([HistoryEntry].self, from: old)
        #expect(entries.first?.batch == nil && entries.first?.count == 3)
    }
}
