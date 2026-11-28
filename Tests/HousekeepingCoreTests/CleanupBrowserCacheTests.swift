import Foundation
import Testing
@testable import HousekeepingCore

/// M24b: Chromium browsers keep their caches one level deeper than Electron apps, in profile folders.
@Suite("CleanupBrowserCaches")
struct CleanupBrowserCacheTests {
    static let support = "~/Library/Application Support"
    static let chrome = "\(support)/Google/Chrome"
    static let chromeID = "com.google.Chrome"
    /// Never listed, whatever their size.
    static let profileData = ["Preferences", "Local State", "Cookies", "History", "Login Data", "Bookmarks",
                              "Default", "Profile 1", "System Profile"]

    static func populate(_ fx: Fixture) throws {
        _ = try fx.plist("/Applications/Google Chrome.app/Contents/Info.plist",
                         ["CFBundleIdentifier": chromeID, "CFBundleName": "Google Chrome"])
        try fx.file("\(chrome)/Local State", bytes: 100)
        try fx.file("\(chrome)/GraphiteDawnCache/index", bytes: 10_000)
        try fx.file("\(chrome)/GPUPersistentCache/GPUCache/index", bytes: 10_000)
        try fx.file("\(chrome)/OptGuideOnDeviceModel/2025.8.8.1141/weights.bin", bytes: 50_000)
        try fx.file("\(chrome)/Default/Preferences", bytes: 2_000)
        try fx.file("\(chrome)/Default/GPUCache/index", bytes: 10_000)
        try fx.file("\(chrome)/Default/Service Worker/CacheStorage/index.txt", bytes: 100)
        try fx.file("\(chrome)/Default/Service Worker/CacheStorage/379f1c/abc_0", bytes: 10_000)
        try fx.file("\(chrome)/Default/Service Worker/ScriptCache/index-dir/the-real-index", bytes: 100)
        try fx.file("\(chrome)/Default/Service Worker/ScriptCache/05f7fc_0", bytes: 10_000)
        try fx.file("\(chrome)/Default/Cache/my-note.txt", bytes: 10_000) // not Chrome's format
        for name in ["Cookies", "History", "Login Data", "Bookmarks"] { try fx.file("\(chrome)/Default/\(name)", bytes: 10_000) }
        try fx.file("\(chrome)/Profile 1/Preferences", bytes: 2_000)
        try fx.file("\(chrome)/Profile 1/Cache/Cache_Data/f_0001", bytes: 10_000)
        try fx.file("\(chrome)/Profile 1/Code Cache/js/abc", bytes: 10_000)
        try fx.file("\(chrome)/System Profile/Preferences", bytes: 2_000)
        // Arc's nested layout, Brave without a root Local State, Edge directly in Application Support.
        try fx.file("\(support)/Arc/User Data/Local State", bytes: 100)
        try fx.file("\(support)/Arc/User Data/Default/Preferences", bytes: 2_000)
        try fx.file("\(support)/Arc/User Data/Default/GPUCache/index", bytes: 10_000)
        try fx.file("\(support)/BraveSoftware/Brave-Browser/Default/Preferences", bytes: 2_000)
        try fx.file("\(support)/BraveSoftware/Brave-Browser/Default/GPUCache/index", bytes: 10_000)
        try fx.file("\(support)/Microsoft Edge/Local State", bytes: 100)
        try fx.file("\(support)/Microsoft Edge/GrShaderCache/index", bytes: 10_000)
        try fx.file("\(support)/Microsoft Edge/Default/Preferences", bytes: 2_000)
        try fx.file("\(support)/Microsoft Edge/Default/GPUCache/index", bytes: 10_000)
    }

    @Test func chromiumCachesAreListedPerProfileAndNeverTheProfileData() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let result = await CleanupWebCacheTests.scan(fx)
        let web = try CleanupWebCacheTests.category(result, CleanupCatalog.appWebCaches)
        let chrome = web.items.filter { $0.ownerBundleID == Self.chromeID }
        #expect(Set(chrome.map(\.title)) == ["Google Chrome · GraphiteDawnCache", "Google Chrome · GPUPersistentCache",
                                             "Google Chrome · GPUCache", // CacheStorage: index.txt sits one level down in real Chrome
                                             "Google Chrome · ScriptCache", "Google Chrome · Cache", "Google Chrome · Code Cache"])
        #expect(chrome.first { $0.title == "Google Chrome · GPUCache" }?.detail == "Profile Default")
        #expect(chrome.first { $0.title == "Google Chrome · Code Cache" }?.detail == "Profile Profile 1")
        #expect(chrome.first { $0.title == "Google Chrome · GraphiteDawnCache" }?.detail == nil)
        #expect(chrome.allSatisfy { $0.risk == .safe && $0.selected && $0.quitOwnerFirst && $0.canTrash })
        #expect(chrome.allSatisfy { $0.allowedRoot.lastPathComponent == "Chrome" && $0.ownerName == "Google Chrome" })
        #expect(result.allItems.allSatisfy { !Self.profileData.contains($0.url.lastPathComponent) })
        #expect(web.items.first { $0.url.path.hasSuffix("Default/Cache") && $0.url.path.contains("Chrome") } == nil)

        let arc = try #require(web.items.first { $0.ownerBundleID == "company.thebrowser.Browser" })
        #expect(arc.title == "Arc · GPUCache" && arc.allowedRoot.lastPathComponent == "User Data")
        #expect(web.items.first { $0.ownerBundleID == "com.brave.Browser" }?.detail == "Profile Default")
        let edge = web.items.filter { $0.ownerBundleID == "com.microsoft.edgemac" }
        #expect(Set(edge.map(\.title)) == ["Microsoft Edge · GrShaderCache", "Microsoft Edge · GPUCache"]) // once each
        // Gemini Nano is a local model, held back while Chrome runs; never a web cache.
        let models = try CleanupWebCacheTests.category(result, CleanupCatalog.aiModels)
        let nano = try #require(models.items.first { $0.url.lastPathComponent == "OptGuideOnDeviceModel" })
        #expect(nano.ownerBundleID == Self.chromeID && nano.risk == .review && nano.quitOwnerFirst)
    }

    @Test func browserCachesAreHeldBackWhileTheBrowserRuns() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let result = await CleanupWebCacheTests.scan(fx, options: CleanupOptions(openApps: ["COM.GOOGLE.CHROME"]))
        let web = try CleanupWebCacheTests.category(result, CleanupCatalog.appWebCaches)
        let chrome = web.items.filter { $0.ownerBundleID == Self.chromeID }
        #expect(chrome.count == 6)
        #expect(chrome.allSatisfy { $0.risk == .review && !$0.selected && $0.detail == "Google Chrome is open · quit it first" })
        #expect(web.items.filter { $0.ownerBundleID == "com.brave.Browser" }.allSatisfy { $0.risk == .safe && $0.selected })
        #expect(OpenOwners.apps(of: web.items, openApps: [Self.chromeID]).map(\.name) == ["Google Chrome"])
    }
}
