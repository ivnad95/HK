import Foundation
import Testing
@testable import HousekeepingCore

/// M24b: fixed developer-tool locations (Tool Caches & Logs) and three more local-model folders.
@Suite("CleanupToolCaches")
struct CleanupToolCacheTests {
    static let now = CleanupDeveloperTests.now
    static let refetched = "Downloaded again on the next install"

    static func populate(_ fx: Fixture) throws {
        _ = try fx.plist("/Applications/Xcode.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.apple.dt.Xcode", "CFBundleName": "Xcode"])
        try fx.file("~/Library/Developer/Xcode/DocumentationCache/v1/index", bytes: 9_000)
        try fx.file("~/Library/Developer/XCTestDevices/ABC/data/x", bytes: 9_000)
        try fx.file("~/.npm/_logs/2026-01-01-debug.log", bytes: 5_000)
        try CleanupDeveloperTests.age(fx, "~/.npm/_logs/2026-01-01-debug.log", days: 45)
        try fx.file("~/.rustup/tmp/dl-123", bytes: 5_000)
        try fx.file("~/.rustup/downloads/abc.tar.xz", bytes: 5_000)
        try CleanupDeveloperTests.age(fx, "~/.rustup/downloads/abc.tar.xz", days: 100)
        try fx.file("~/.pub-cache/hosted/pub.dev/http-1.0.0/lib/http.dart", bytes: 5_000)
        try fx.file("~/Library/Caches/gopls/x", bytes: 5_000)
        try fx.file("~/Library/Caches/com.example.app/data.bin", bytes: 5_000)
        try fx.file("~/.keras/models/weights.h5", bytes: 5_000)
        try fx.file("~/Library/Application Support/nomic.ai/GPT4All/model.gguf", bytes: 5_000)
    }

    @Test func toolCachesCarryTheirRegenerationNoteAndOnlyStaleLogsAreTicked() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let result = await CleanupWebCacheTests.scan(fx, options: CleanupOptions(now: Self.now))
        let tools = try CleanupWebCacheTests.category(result, CleanupCatalog.toolCaches)
        #expect(CleanupCatalog.all.contains { $0.id == tools.id } && tools.info.group.id == CleanupCatalog.developer.id)
        let byName = Dictionary(uniqueKeysWithValues: tools.items.map { ($0.url.lastPathComponent, $0) })
        #expect(Set(byName.keys) == ["DocumentationCache", "_logs", "tmp", "downloads", "hosted", "gopls"]) // XCTestDevices: Simulator Caches
        #expect(tools.items.allSatisfy { $0.canTrash && $0.detail != nil })
        // Logs and temporary folders are ticked once nothing in them changed for a month; downloads never.
        #expect(byName["_logs"]?.risk == .safe && byName["_logs"]?.selected == true)
        #expect(byName["tmp"]?.risk == .review)
        #expect(byName["downloads"]?.risk == .review && byName["downloads"]?.detail == Self.refetched)
        #expect(byName["hosted"]?.risk == .review && byName["hosted"]?.title == "Flutter")
        let xcodeItems = tools.items.filter { $0.ownerBundleID == "com.apple.dt.Xcode" }
        #expect(xcodeItems.count == 1 && xcodeItems.allSatisfy { $0.ownerName == "Xcode" && $0.quitOwnerFirst && $0.risk == .review })
        // A Library/Caches child claimed here isn't a User Cache as well.
        let caches = try CleanupWebCacheTests.category(result, CleanupCatalog.userCaches)
        #expect(caches.items.map(\.url.lastPathComponent) == ["com.example.app"])
        let models = try CleanupWebCacheTests.category(result, CleanupCatalog.aiModels)
        #expect(Set(models.items.map(\.title)) == ["Keras", "GPT4All"])
    }

    @Test func xcodeToolCachesAreHeldBackWhileXcodeRuns() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let result = await CleanupWebCacheTests.scan(fx, options: CleanupOptions(openApps: ["com.apple.dt.xcode"], now: Self.now))
        let tools = try CleanupWebCacheTests.category(result, CleanupCatalog.toolCaches)
        let xcodeItems = tools.items.filter { $0.ownerBundleID == "com.apple.dt.Xcode" }
        #expect(xcodeItems.count == 1 && xcodeItems.allSatisfy { $0.detail == "Xcode is open · quit it first" })
        #expect(tools.items.first { $0.url.lastPathComponent == "_logs" }?.risk == .safe) // no owner: unaffected
        #expect(OpenOwners.heldBack(tools.items, openApps: ["com.apple.dt.Xcode"]).count == 1)
    }
}
