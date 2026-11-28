import Foundation
import Testing
@testable import HousekeepingCore

/// M24b: logs and Crashpad queues that apps keep beside their data in Application Support, listed as User Logs.
@Suite("CleanupAppLogs")
struct CleanupAppLogTests {
    static let support = "~/Library/Application Support"

    static func populate(_ fx: Fixture) throws {
        _ = try fx.plist("/Applications/Example.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.example.app", "CFBundleName": "Example"])
        try fx.file("~/Library/Logs/Example/run.log", bytes: 8_000)
        try fx.file("\(support)/Example/logs/main.log", bytes: 8_000)
        try fx.file("\(support)/Example/Crashpad/completed/report.dmp", bytes: 10_000)
        try fx.file("\(support)/Example/Crashpad/pending/tiny.dmp", bytes: 100) // under 4 KB: not worth listing
        try fx.file("\(support)/Example/Crashpad/settings.dat", bytes: 40)       // the client ID: never listed
        try fx.dir("\(support)/Example/Crashpad/new")
        try fx.file("\(support)/Example/User Data/notes.db", bytes: 50_000)       // the app's own data
        try fx.file("\(support)/Unknown Tool/Logs/a.log", bytes: 5_000)
        try fx.file("\(support)/Claude/logs/x.log", bytes: 5_000)                 // AI Clutter lists this one
        try fx.file("\(support)/Google/Chrome/Crashpad/completed/c.dmp", bytes: 9_000)
    }

    @Test func appLogsAndCrashQueuesAreUserLogsWithTheAppAsOwner() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let result = await CleanupWebCacheTests.scan(fx)
        let logs = try CleanupWebCacheTests.category(result, CleanupCatalog.userLogs)
        let paths = Set(logs.items.map { $0.url.path.replacingOccurrences(of: fx.home.path + "/Library/", with: "") })
        #expect(paths == ["Logs/Example", "Application Support/Example/logs", "Application Support/Example/Crashpad/completed",
                          "Application Support/Unknown Tool/Logs", "Application Support/Google/Chrome/Crashpad/completed"])
        let example = logs.items.filter { $0.ownerBundleID == "com.example.app" }
        #expect(example.count == 3 && example.allSatisfy { $0.risk == .safe && $0.selected && $0.quitOwnerFirst })
        #expect(example.allSatisfy { $0.allowedRoot.lastPathComponent == "Example" || $0.allowedRoot.lastPathComponent == "Logs" })
        #expect(Set(example.map(\.title)) == ["Example", "Example · logs", "Example · Crashpad completed"])
        let unknown = try #require(logs.items.first { $0.url.lastPathComponent == "Logs" })
        #expect(unknown.risk == .review && unknown.title == "Unknown Tool · Logs" && unknown.ownerBundleID == nil)
        let chrome = try #require(logs.items.first { $0.url.path.contains("Chrome") })
        #expect(chrome.ownerBundleID == "com.google.Chrome" && chrome.risk == .safe)
        #expect(result.allItems.filter { $0.url.path.hasSuffix("Claude/logs") }.map(\.category) == [CleanupCatalog.aiAppCaches.id])
    }

    @Test func appLogsAreHeldBackWhileTheAppRuns() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let result = await CleanupWebCacheTests.scan(fx, options: CleanupOptions(openApps: ["com.example.app"]))
        let logs = try CleanupWebCacheTests.category(result, CleanupCatalog.userLogs)
        let example = logs.items.filter { $0.ownerBundleID == "com.example.app" }
        #expect(example.count == 3)
        #expect(example.allSatisfy { $0.risk == .review && !$0.selected && $0.detail == "Example is open · quit it first" })
        #expect(OpenOwners.heldBack(logs.items, openApps: ["com.example.app"]).count == 3)
        #expect(logs.items.first { $0.url.path.contains("Chrome") }?.risk == .safe)
    }
}
