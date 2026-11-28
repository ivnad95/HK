import Foundation
import Testing
@testable import HousekeepingCore

@Suite("ApplicationsLeftovers")
struct ApplicationsLeftoversTests {
    static func hdiutil(mounted: [String], status: Int32 = 0) -> RecordingCommandRunner {
        let images = mounted.map { "<dict><key>image-path</key><string>\($0)</string></dict>" }.joined()
        let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>images</key><array>\(images)</array></dict></plist>
            """
        return RecordingCommandRunner { _, _ in CommandResult(status: status, stdout: status == 0 ? plist : "", stderr: "") }
    }

    func scanner(_ fx: Fixture, runner: (any CommandRunning)?, ignore: [IgnoreRule] = [],
                 elsewhere: @escaping @Sendable (String) -> Bool = { _ in false }) -> LeftoversScanner {
        var scanner = LeftoversScanner(roots: fx.roots, runner: runner, ignore: ignore,
                                       pathGuard: PathGuardTests.makeGuard(fx), isInstalledElsewhere: elsewhere)
        scanner.ownBundleID = "app.housekeeping.mac"
        return scanner
    }

    func titles(_ result: ModuleResult, _ info: CategoryInfo) -> Set<String> {
        Set(result.categories.first { $0.id == info.id }?.items.map(\.title) ?? [])
    }

    static func populate(_ fx: Fixture) throws {
        try fx.appBundle("/Applications/Notes.app", bundleID: "com.example.notes")
        for path in ["~/Library/Application Support/com.gone.app/data", "~/Library/Application Support/SomeTool/data",
                     "~/Library/Caches/com.gone.app/c", "~/Library/Caches/com.example.notes/c",
                     "~/Library/Caches/com.example.notes.helper/c", "~/Library/Caches/com.apple.Safari/c",
                     "~/Library/Caches/com.elsewhere.app.cache/c", "~/Library/Caches/app.housekeeping.mac/c",
                     "~/Library/Containers/com.gone.app/Data/x", "~/Library/Group Containers/group.com.gone.app/x",
                     "~/Library/Saved Application State/com.gone.app.savedState/w",
                     "~/Library/Preferences/com.gone.app.plist", "~/Library/Preferences/com.apple.finder.plist",
                     "~/Library/Preferences/ByHost/com.gone.app.\(ApplicationsComponentTests.uuid).plist",
                     "~/Library/HTTPStorages/com.gone.app/h", "~/Library/Logs/com.gone.app/l.log",
                     "~/Library/Application Scripts/com.gone.app.share/s", "~/Library/Caches/com.example.updater/u"] {
            try fx.file(path, bytes: 1024)
        }
    }

    @Test func findsOrphanedBundleIDFolders() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let result = await scanner(fx, runner: nil, elsewhere: { $0 == "com.elsewhere.app" }).scan()
        #expect(titles(result, LeftoversCatalog.support) == ["com.gone.app", "com.gone.app.share"])
        #expect(titles(result, LeftoversCatalog.caches) == ["com.gone.app", "com.example.updater"])
        let updater = result.allItems.first { $0.title == "com.example.updater" }
        #expect(updater?.detail == "Same developer as Notes, which is installed. It may still use this.")
        #expect(result.allItems.first { $0.title == "com.gone.app" }?.detail == nil)
        #expect(titles(result, LeftoversCatalog.preferences) == ["com.gone.app.plist", "com.gone.app.\(ApplicationsComponentTests.uuid).plist"])
        #expect(titles(result, LeftoversCatalog.containers) == ["com.gone.app"])
        #expect(titles(result, LeftoversCatalog.savedState) == ["com.gone.app.savedState"])
        #expect(titles(result, LeftoversCatalog.logs) == ["com.gone.app"])
        #expect(titles(result, LeftoversCatalog.webData) == ["com.gone.app"])
        let leftovers = result.categories.filter { $0.info.group == LeftoversCatalog.leftovers }.flatMap(\.items)
        // Review only: never preselected, grouped by the orphaned ID.
        #expect(leftovers.allSatisfy { $0.risk == .review && !$0.selected && $0.canTrash })
        #expect(Set(leftovers.compactMap(\.ownerName)) == ["com.gone.app", "com.gone.app.share", "com.example.updater"])
    }

    @Test func ignoreRulesApply() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let rules = [IgnoreRule(module: .applications, target: .itemID("com.gone.app")),
                     IgnoreRule(module: .applications, target: .pathPrefix(fx.resolve("~/Library/Application Scripts").path))]
        let result = await scanner(fx, runner: nil, ignore: rules).scan()
        let left = result.categories.filter { $0.info.group == LeftoversCatalog.leftovers }.flatMap(\.items)
        #expect(Set(left.map(\.title)) == ["com.elsewhere.app.cache", "com.example.updater"]) // not ignored
    }

    @Test func unusedInstallersSkipMountedImages() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let old = Date().addingTimeInterval(-30 * 86_400)
        for name in ["Old.dmg", "Fresh.dmg", "Mounted.dmg", "Setup.pkg", "Tools/Inner.dmg", "Photo.jpg"] {
            let url = try fx.file("~/Downloads/\(name)", bytes: 4096)
            if name != "Fresh.dmg" { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path) }
        }
        try fx.file("~/Downloads/Thing.app/Contents/Resources/payload.dmg", bytes: 10) // packages aren't entered
        let mounted = fx.resolve("~/Downloads/Mounted.dmg").path
        let runner = Self.hdiutil(mounted: [mounted])
        let result = await scanner(fx, runner: runner).scan()
        #expect(titles(result, LeftoversCatalog.diskImages) == ["Old.dmg", "Fresh.dmg", "Inner.dmg"])
        #expect(titles(result, LeftoversCatalog.packages) == ["Setup.pkg"])
        let images = try #require(result.categories.first { $0.id == LeftoversCatalog.diskImages.id }).items
        #expect(images.first { $0.title == "Old.dmg" }?.selected == true)
        #expect(images.first { $0.title == "Fresh.dmg" }?.risk == .review) // under a week old
        #expect(runner.calls == [["/usr/bin/hdiutil", "info", "-plist"]])
    }

    @Test func unknownMountStateIsReviewOnly() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = try fx.file("~/Downloads/Old.dmg", bytes: 4096)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-30 * 86_400)], ofItemAtPath: url.path)
        let result = await scanner(fx, runner: Self.hdiutil(mounted: [], status: 1)).scan()
        let item = try #require(result.categories.first { $0.id == LeftoversCatalog.diskImages.id }?.items.first)
        #expect(item.risk == .review && item.detail == "Couldn't check whether it's mounted")
    }

    @Test func permissionDeniedAndEmpty() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let empty = await scanner(fx, runner: Self.hdiutil(mounted: [])).scan()
        #expect(empty.totalSize == 0 && empty.categories.allSatisfy { $0.needsPermission == nil })

        try fx.file("~/Downloads/Old.dmg", bytes: 10)
        try fx.file("~/Library/Caches/com.gone.app/c", bytes: 10)
        fx.lock(fx.resolve("~/Downloads"))
        fx.lock(fx.resolve("~/Library/Caches"))
        let denied = await scanner(fx, runner: Self.hdiutil(mounted: [])).scan()
        #expect(denied.categories.first { $0.id == LeftoversCatalog.diskImages.id }?.needsPermission == .fullDiskAccess)
        #expect(denied.categories.first { $0.id == LeftoversCatalog.caches.id }?.needsPermission == .fullDiskAccess)
    }

    @Test func scanIsReadOnly() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        try fx.file("~/Downloads/Old.dmg", bytes: 10)
        let before = try CleanupScannerTests().snapshot(fx.root)
        _ = await scanner(fx, runner: Self.hdiutil(mounted: [])).scan()
        #expect(try CleanupScannerTests().snapshot(fx.root) == before)
    }

    @Test func parsesHdiutilPlist() {
        let data = Data("""
            <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>images</key><array>
            <dict><key>image-path</key><string>/tmp/hk-none/A.dmg</string></dict><dict><key>owner-uid</key><integer>0</integer></dict>
            </array></dict></plist>
            """.utf8)
        #expect(MountedImages.parse(data) == ["/tmp/hk-none/A.dmg"])
        #expect(MountedImages.parse(Data("not a plist".utf8)) == nil)
    }
}
