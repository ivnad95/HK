import Foundation
import Testing
@testable import HousekeepingCore

/// M18 Developer Junk and Package Caches, against fixture trees.
@Suite("CleanupDeveloper")
struct CleanupDeveloperTests {
    static let now = Date()
    static func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    static func scan(_ fx: Fixture, options: CleanupOptions = CleanupOptions(now: now)) async -> ModuleResult {
        await CleanupScanner(roots: fx.roots, pathGuard: PathGuardTests.makeGuard(fx), options: options).scan()
    }

    static func category(_ result: ModuleResult, _ info: CategoryInfo) throws -> CategoryResult {
        try #require(result.categories.first { $0.id == info.id })
    }

    static func age(_ fx: Fixture, _ path: String, days: Double) throws {
        let url = fx.resolve(path)
        try FileManager.default.setAttributes([.modificationDate: daysAgo(days)], ofItemAtPath: url.path)
    }

    @Test func xcodeBuildDataTicksGoneAndStaleProjects() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let data = "~/Library/Developer/Xcode/DerivedData"
        try fx.dir("/Projects/Live/Live.xcodeproj")
        try fx.dir("/Projects/Old/Old.xcodeproj")
        // Gone: the project folder no longer exists.
        _ = try fx.plist("\(data)/Gone-abc/info.plist", ["WorkspacePath": "/Projects/Gone/Gone.xcodeproj"])
        try fx.file("\(data)/Gone-abc/Build/x.o", bytes: 9_000)
        // Live: built today.
        _ = try fx.plist("\(data)/Live-def/info.plist", ["WorkspacePath": "/Projects/Live/Live.xcodeproj",
                                                         "LastAccessedDate": Self.daysAgo(0.5)])
        try fx.file("\(data)/Live-def/Build/y.o", bytes: 9_000)
        // Old: not built for 60 days (by its files and Xcode's own date).
        _ = try fx.plist("\(data)/Old-ghi/info.plist", ["WorkspacePath": "/Projects/Old/Old.xcodeproj",
                                                        "LastAccessedDate": Self.daysAgo(60)])
        try fx.file("\(data)/Old-ghi/Build/z.o", bytes: 9_000)
        for path in ["Old-ghi/Build/z.o", "Old-ghi/info.plist", "Gone-abc/Build/x.o"] { try Self.age(fx, "\(data)/\(path)", days: 60) }
        // Files untouched for 45 days in a folder that changed today: the files decide.
        try fx.dir("/Projects/Quiet/Quiet.xcodeproj")
        _ = try fx.plist("\(data)/Quiet-mno/info.plist", ["WorkspacePath": "/Projects/Quiet/Quiet.xcodeproj"])
        try fx.file("\(data)/Quiet-mno/Index/records", bytes: 9_000)
        for path in ["Quiet-mno/info.plist", "Quiet-mno/Index/records"] { try Self.age(fx, "\(data)/\(path)", days: 45) }
        // On a drive that isn't connected: only the age rule applies.
        _ = try fx.plist("\(data)/Ext-jkl/info.plist", ["WorkspacePath": "/Volumes/Ext/Ext.xcodeproj"])
        try fx.file("\(data)/Ext-jkl/Build/w.o", bytes: 9_000)

        let build = try Self.category(await Self.scan(fx), CleanupCatalog.xcodeBuildData)
        let byTitle = Dictionary(uniqueKeysWithValues: build.items.map { ($0.title, $0) })
        #expect(byTitle["Quiet.xcodeproj"]?.risk == .safe)
        #expect(byTitle["Gone.xcodeproj"]?.risk == .safe && byTitle["Gone.xcodeproj"]?.detail == "Project no longer exists")
        #expect(byTitle["Live.xcodeproj"]?.risk == .review && byTitle["Live.xcodeproj"]?.detail == "Used in the last 30 days")
        #expect(byTitle["Old.xcodeproj"]?.risk == .safe && byTitle["Old.xcodeproj"]?.selected == true)
        #expect(byTitle["Old.xcodeproj"]?.detail?.hasPrefix("Unchanged for") == true)
        #expect(byTitle["Ext.xcodeproj"]?.risk == .review)
        #expect(build.items.allSatisfy { $0.ownerName == "Xcode" && $0.canTrash && $0.quitOwnerFirst })
    }

    @Test func deviceSupportUsesAgeAndArchivesAreNeverTicked() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let support = "~/Library/Developer/Xcode/iOS DeviceSupport"
        try fx.file("\(support)/17.0 (21A329)/Symbols/a", bytes: 8_000)
        try Self.age(fx, "\(support)/17.0 (21A329)/Symbols/a", days: 200)
        try Self.age(fx, "\(support)/17.0 (21A329)/Symbols", days: 200)
        try Self.age(fx, "\(support)/17.0 (21A329)", days: 200)
        try fx.file("\(support)/18.2 (22C152)/Symbols/b", bytes: 8_000)
        _ = try fx.plist("~/Library/Developer/Xcode/Archives/2026-01-02/Shop 1-2-26.xcarchive/Info.plist",
                         ["Name": "Shop", "ApplicationProperties": ["CFBundleShortVersionString": "2.4"],
                          "CreationDate": Self.daysAgo(100)])
        try fx.file("~/Library/Developer/Xcode/Archives/2026-01-02/Shop 1-2-26.xcarchive/dSYMs/x", bytes: 5_000)
        // M24b: dyld caches sit per host build and runtime build; without simctl (no Xcode here) every one is safe.
        try fx.file("~/Library/Developer/CoreSimulator/Caches/dyld/24A335/com.apple.CoreSimulator.SimRuntime.iOS-18-0.22A3362/cache.bin",
                    bytes: 6_000)
        try fx.file("~/Library/Developer/Xcode/UserData/Previews/Simulator Devices/d.bin", bytes: 6_000)

        let result = await Self.scan(fx)
        let devices = try Self.category(result, CleanupCatalog.deviceSupport)
        #expect(devices.items.first { $0.title == "iOS 17.0 (21A329)" }?.risk == .safe)
        #expect(devices.items.first { $0.title == "iOS 18.2 (22C152)" }?.risk == .review)
        let archive = try #require(try Self.category(result, CleanupCatalog.xcodeArchives).items.first)
        #expect(archive.title == "Shop 2.4" && archive.risk == .review && !archive.selected && archive.canTrash)
        #expect(archive.detail?.hasPrefix("Archived ") == true)
        let simulator = try Self.category(result, CleanupCatalog.simulatorCaches)
        #expect(Set(simulator.items.map(\.title)) == ["Simulator · dyld · iOS-18-0.22A3362", "Previews · Simulator Devices"])
        #expect(simulator.items.allSatisfy { $0.risk == .safe && $0.selected })
    }

    @Test func packageCachesAreListedNotTickedAndNotCountedTwice() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/.npm/_cacache/content-v2/sha512/aa", bytes: 30_000)
        try fx.file("~/.cache/uv/archive-v0/x/file.py", bytes: 20_000)
        try fx.file("~/Library/Caches/Homebrew/downloads/pkg.tar.gz", bytes: 40_000)
        try fx.file("~/Library/Caches/com.example.app/data.bin", bytes: 10_000)
        try fx.file("~/.npm/_logs/debug.log", bytes: 1_000) // not a rule: stays out
        try fx.file("~/.cache/UV-other/x", bytes: 1_000)    // name differs: stays out

        let result = await Self.scan(fx)
        let packages = try Self.category(result, CleanupCatalog.packageCaches)
        #expect(Set(packages.items.map(\.title)) == ["npm", "uv", "Homebrew"])
        #expect(packages.items.allSatisfy { $0.risk == .review && !$0.selected && $0.canTrash })
        #expect(packages.items.first { $0.title == "npm" }?.detail == "Downloaded again on the next install")
        // Homebrew's folder lives in ~/Library/Caches, but only Package Caches reports it.
        let caches = try Self.category(result, CleanupCatalog.userCaches)
        #expect(caches.items.map(\.url.lastPathComponent) == ["com.example.app"])
        #expect(result.allItems.filter { $0.url.lastPathComponent == "Homebrew" }.count == 1)
    }

    @Test func clonedPackageCacheReportsSharedBytes() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let source = try fx.file("~/.bun/install/cache/pkg@1/index.js", bytes: 200_000)
        try fx.dir("~/Projects/app/node_modules/pkg")
        let clone = fx.resolve("~/Projects/app/node_modules/pkg/index.js")
        try #require(clonefile(source.path, clone.path, 0) == 0)
        let item = try #require(try Self.category(await Self.scan(fx), CleanupCatalog.packageCaches).items.first)
        #expect(item.title == "Bun" && item.sharedSize > 0 && item.sharedSize <= item.allocatedSize)
    }

    @Test func symlinkedToolFolderIsNotFollowed() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/outside/big.bin", bytes: 500_000)
        try fx.symlink("~/.npm/_cacache", to: fx.resolve("/outside").path)
        try fx.dir("~/Library/Developer/Xcode")
        try fx.symlink("~/Library/Developer/Xcode/DerivedData", to: fx.resolve("/outside").path)
        let result = await Self.scan(fx)
        // The npm link is listed as a link (no size, so dropped); DerivedData behind a link isn't opened.
        #expect(try Self.category(result, CleanupCatalog.packageCaches).items.isEmpty)
        #expect(try Self.category(result, CleanupCatalog.xcodeBuildData).items.isEmpty)
        #expect(result.totalSize < 100_000)
    }

    @Test func unreadableDeveloperFolderNeedsAccess() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let data = try fx.dir("~/Library/Developer/Xcode/DerivedData")
        try fx.file("~/Library/Developer/Xcode/DerivedData/A-1/x", bytes: 1_000)
        fx.lock(data)
        let build = try Self.category(await Self.scan(fx), CleanupCatalog.xcodeBuildData)
        #expect(build.needsPermission == .fullDiskAccess && build.items.isEmpty)
    }

    @Test func smartCareAndMenuBarSkipPackageCachesAndSimulators() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/.npm/_cacache/x", bytes: 30_000)
        let full = await Self.scan(fx)
        #expect(full.categories.map(\.id) == CleanupCatalog.all.map(\.id))
        let quick = await CleanupScanner(roots: fx.roots, pathGuard: PathGuardTests.makeGuard(fx),
                                         skipping: CleanupScanner.reviewOnlySlow).scan()
        // M24b review: the simulator part runs simctl, so the quick scans skip it too.
        #expect(quick.categories.map(\.id) == CleanupCatalog.all.map(\.id).filter { $0 != "packageCaches" && $0 != "simulatorCaches" })
    }

    @Test func ageWording() {
        #expect(CleanupText.age(idle: 150 * 86_400, threshold: 30 * 86_400) == "Unchanged for 5 months")
        #expect(CleanupText.age(idle: 2 * 86_400, threshold: 30 * 86_400) == "Used in the last 30 days")
        #expect(CleanupText.age(idle: 800 * 86_400, threshold: 90 * 86_400) == "Unchanged for 2 years")
    }
}

extension CleanupDeveloperTests {
    /// M19: Poetry's folder (project environments inside) is no longer ticked as a user cache.
    @Test func poetryIsAPackageCacheNotATickedUserCache() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Caches/pypoetry/virtualenvs/app-py3.12/bin/python", bytes: 20_000)
        try fx.file("~/Library/Caches/pypoetry/cache/repositories/pypi/x", bytes: 5_000)
        try fx.file("~/Library/Caches/composer/files/a.zip", bytes: 5_000)
        let result = await Self.scan(fx)
        #expect(try Self.category(result, CleanupCatalog.userCaches).items.isEmpty)
        let packages = try Self.category(result, CleanupCatalog.packageCaches)
        #expect(Set(packages.items.map(\.url.lastPathComponent)) == ["virtualenvs", "cache", "composer"])
        #expect(packages.items.allSatisfy { !$0.selected })
    }
}
