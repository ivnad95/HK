import Foundation
import Testing
@testable import HousekeepingCore

/// M24b: User Caches that aren't one app's own cache (shared vendor folders, data kept as a cache), and two Apple
/// folders that are safe after all.
@Suite("CleanupUserCacheRules")
struct CleanupUserCacheRuleTests {
    static let caches = "~/Library/Caches"
    static let sharedNote = "Shared by several apps · quit them first"

    static func populate(_ fx: Fixture) throws {
        _ = try fx.plist("/Applications/IntelliJ IDEA.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.jetbrains.intellij", "CFBundleName": "IntelliJ IDEA"])
        _ = try fx.plist("/Applications/Google Chrome.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.google.Chrome", "CFBundleName": "Google Chrome"])
        _ = try fx.plist("/Applications/Xcode.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.apple.dt.Xcode", "CFBundleName": "Xcode"])
        _ = try fx.plist("/Applications/Example.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.example.app", "CFBundleName": "Example"])
        try fx.file("\(caches)/JetBrains/IntelliJIdea2025.2/caches/index.bin", bytes: 20_000)
        try fx.file("\(caches)/JetBrains/PyCharm2025.1/caches/index.bin", bytes: 20_000)
        try fx.file("\(caches)/Google/Chrome/Default/Cache/Cache_Data/f_0001", bytes: 20_000)
        try fx.file("\(caches)/Google/AndroidStudio2025.1/x", bytes: 5_000)
        try fx.file("\(caches)/Adobe/Fonts/f.ttf", bytes: 5_000)
        try fx.file("\(caches)/CloudKit/CloudKitMetadata", bytes: 5_000)
        try fx.file("\(caches)/com.spotify.client/Storage/offline.bnk", bytes: 5_000)
        try fx.file("\(caches)/com.apple.QuickLook.thumbnailcache/index.sqlite", bytes: 5_000)
        try fx.file("\(caches)/com.apple.dt.Xcode/Cache.db", bytes: 5_000)
        try fx.file("\(caches)/com.apple.Safari/cache.db", bytes: 5_000)
        try fx.file("\(caches)/com.example.app/data.bin", bytes: 5_000)
    }

    @Test func sharedAndDataCachesAreReviewWhileTwoAppleFoldersAreSafe() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let caches = try CleanupWebCacheTests.category(await CleanupWebCacheTests.scan(fx), CleanupCatalog.userCaches)
        let byName = Dictionary(uniqueKeysWithValues: caches.items.map { ($0.url.lastPathComponent, $0) })
        for vendor in ["JetBrains", "Google", "Adobe"] {
            #expect(byName[vendor]?.risk == .review && byName[vendor]?.selected == false, "\(vendor)")
            #expect(byName[vendor]?.detail == Self.sharedNote, "\(vendor)")
            #expect(byName[vendor]?.ownerBundleID == nil, "\(vendor)") // nothing to hold back for: no app is open
        }
        for data in ["CloudKit", "com.spotify.client"] {
            #expect(byName[data]?.risk == .review && byName[data]?.detail == "Holds app data, not only a cache", "\(data)")
        }
        let thumbnails = try #require(byName["com.apple.QuickLook.thumbnailcache"])
        #expect(thumbnails.risk == .safe && thumbnails.selected && thumbnails.ownerName == AppIndex.macOSOwner)
        let xcode = try #require(byName["com.apple.dt.Xcode"])
        #expect(xcode.risk == .safe && xcode.selected && xcode.ownerName == "Xcode" && xcode.quitOwnerFirst)
        #expect(byName["com.apple.Safari"]?.risk == .review) // other Apple folders stay as they were
        #expect(byName["com.example.app"]?.risk == .safe)
    }

    @Test func sharedVendorFolderIsHeldBackWhenOneOfItsAppsIsOpen() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let options = CleanupOptions(openApps: ["com.jetbrains.intellij", "com.google.chrome", "com.apple.dt.xcode"])
        let caches = try CleanupWebCacheTests.category(await CleanupWebCacheTests.scan(fx, options: options),
                                                       CleanupCatalog.userCaches)
        let byName = Dictionary(uniqueKeysWithValues: caches.items.map { ($0.url.lastPathComponent, $0) })
        // The IDE's folder is named with a version, the browser's after the product: both resolve to the open app.
        let jetbrains = try #require(byName["JetBrains"])
        #expect(jetbrains.ownerBundleID == "com.jetbrains.intellij" && jetbrains.detail == "IntelliJ IDEA is open · quit it first")
        #expect(jetbrains.quitOwnerFirst && OpenOwners.heldBack([jetbrains], openApps: ["com.jetbrains.intellij"]).count == 1)
        #expect(byName["Google"]?.detail == "Google Chrome is open · quit it first")
        #expect(byName["Adobe"]?.detail == Self.sharedNote)
        #expect(byName["com.apple.dt.Xcode"]?.risk == .review && byName["com.apple.dt.Xcode"]?.detail == "Xcode is open · quit it first")
    }
}
