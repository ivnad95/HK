import Foundation
import Testing
@testable import HousekeepingCore

/// M22 Step 4: Cleanup's ages and project folders from Settings › Scanning, against fixture trees.
@Suite("Cleanup settings")
struct CleanupSettingsTests {
    /// The item at `path` in `info`'s category, scanned with `settings` (defaults when nil).
    static func item(_ fx: Fixture, _ path: String, in info: CategoryInfo, settings: CleanupSettings = CleanupSettings(),
                     fullDiskAccess: Bool = false) async throws -> ScanItem? {
        let options = CleanupOptions(fullDiskAccess: fullDiskAccess, now: CleanupDeveloperTests.now, settings: settings)
        return try CleanupProjectTests.items(await CleanupDeveloperTests.scan(fx, options: options), info)[fx.resolve(path).path]
    }

    @Test func buildDataDaysTickYoungerDerivedData() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let path = "~/Library/Developer/Xcode/DerivedData/ModuleCache.noindex"
        try fx.file("\(path)/x.pcm", bytes: 9_000)
        try CleanupProjectTests.ageTree(fx, path, days: 20)
        var settings = CleanupSettings()
        settings.buildDataDays = 10
        #expect(try await Self.item(fx, path, in: CleanupCatalog.xcodeBuildData)?.risk == .review)
        let ticked = try #require(try await Self.item(fx, path, in: CleanupCatalog.xcodeBuildData, settings: settings))
        #expect(ticked.risk == .safe && ticked.selected)
    }

    @Test func deviceSupportDaysTickYoungerVersions() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let path = "~/Library/Developer/Xcode/iOS DeviceSupport/18.0 (22A3354)"
        try fx.file("\(path)/Symbols/a", bytes: 8_000)
        try CleanupProjectTests.ageTree(fx, path, days: 40)
        var settings = CleanupSettings()
        settings.deviceSupportDays = 30
        #expect(try await Self.item(fx, path, in: CleanupCatalog.deviceSupport)?.risk == .review)
        #expect(try await Self.item(fx, path, in: CleanupCatalog.deviceSupport, settings: settings)?.risk == .safe)
    }

    @Test func dependencyDaysTickYoungerProjects() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try CleanupProjectTests.node(fx, "~/Developer/app")
        try CleanupProjectTests.ageTree(fx, "~/Developer/app", days: 20)
        var settings = CleanupSettings()
        settings.dependencyDays = 14
        let path = "~/Developer/app/node_modules"
        #expect(try await Self.item(fx, path, in: CleanupCatalog.projectDependencies)?.risk == .review)
        #expect(try await Self.item(fx, path, in: CleanupCatalog.projectDependencies, settings: settings)?.risk == .safe)
    }

    @Test func dependenciesListedButNeverTickedWhenTickingIsOff() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try CleanupProjectTests.node(fx, "~/Developer/app")
        try CleanupProjectTests.ageTree(fx, "~/Developer/app", days: 400)
        var settings = CleanupSettings()
        settings.tickDependencies = false
        let path = "~/Developer/app/node_modules"
        #expect(try await Self.item(fx, path, in: CleanupCatalog.projectDependencies)?.risk == .safe)
        let listed = try #require(try await Self.item(fx, path, in: CleanupCatalog.projectDependencies, settings: settings))
        #expect(listed.risk == .review && !listed.selected && listed.canTrash)
    }

    @Test func projectFoldersReplaceTheHomeFolder() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        for project in ["~/Developer/home-app", "/Work/a/b/deep-app", "~/Documents/doc-app"] {
            try CleanupProjectTests.node(fx, project)
            try CleanupProjectTests.ageTree(fx, project, days: 90)
        }
        let info = CleanupCatalog.projectDependencies
        // Default: the home folder; /Work isn't searched.
        #expect(try await Self.item(fx, "/Work/a/b/deep-app/node_modules", in: info) == nil)
        #expect(try await Self.item(fx, "~/Developer/home-app/node_modules", in: info)?.risk == .safe)
        // Chosen folders (nested on purpose: still listed once), three levels down; the home folder is no longer searched,
        // and a chosen folder in Documents is read only with Full Disk Access.
        var settings = CleanupSettings()
        settings.projectFolders = ["/Work", "/Work/a", "~/Documents"].map { fx.resolve($0).path }
        let found = try CleanupProjectTests.items(
            await CleanupDeveloperTests.scan(fx, options: CleanupOptions(now: CleanupDeveloperTests.now, settings: settings)),
            info)
        #expect(Set(found.keys) == [fx.resolve("/Work/a/b/deep-app/node_modules").path])
        #expect(try await Self.item(fx, "~/Documents/doc-app/node_modules", in: info, settings: settings,
                                    fullDiskAccess: true)?.risk == .safe)
    }

    @Test func oldSettingsFilesDecodeToTodaysCleanupRules() throws {
        let before = Data(#"{"ignoreRules":[],"reduceMotion":true}"#.utf8)
        let cleanup = try JSONFile.decoder.decode(AppSettings.self, from: before).cleanup
        #expect(cleanup == CleanupSettings())
        #expect(cleanup.buildDataDays == 30 && cleanup.deviceSupportDays == 90 && cleanup.dependencyDays == 60)
        #expect(cleanup.tickDependencies && cleanup.projectFolders.isEmpty)
        let partial = Data(#"{"cleanup":{"buildDataDays":10}}"#.utf8)
        let some = try JSONFile.decoder.decode(AppSettings.self, from: partial).cleanup
        #expect(some.buildDataDays == 10 && some.dependencyDays == 60 && some.tickDependencies)
        // A hand-edited file is held to 1...365 days.
        #expect(CleanupSettings.seconds(0) == 86_400 && CleanupSettings.seconds(5_000) == 365 * 86_400)
    }
}
