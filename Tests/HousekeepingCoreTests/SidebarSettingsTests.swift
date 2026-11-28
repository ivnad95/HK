import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Sidebar setting")
struct SidebarSettingsTests {
    @Test func defaultsToAutoCollapse() {
        #expect(AppSettings().keepSidebarExpanded == false)
    }

    @Test func missingKeyDecodesToDefault() throws {
        // A settings file written before M11: no sidebar key, other values kept.
        let older = Data(#"{"reduceMotion":true,"playSounds":false,"showDockIcon":false}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: older)
        #expect(settings.keepSidebarExpanded == false)
        #expect(settings.reduceMotion)
        #expect(!settings.playSounds)
        #expect(!settings.showDockIcon)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)) == AppSettings())
    }

    @Test(arguments: [true, false])
    func codableRoundTrip(keep: Bool) throws {
        var settings = AppSettings()
        settings.keepSidebarExpanded = keep
        settings.reduceMotion = true
        let data = try JSONEncoder().encode(settings)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["keepSidebarExpanded"] as? Bool == keep)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data) == settings)
    }

    @Test func storeRoundTripInFixture() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let store = SettingsStore(roots: fx.roots)
        #expect(store.settings.keepSidebarExpanded == false) // no file yet
        store.update { $0.keepSidebarExpanded = true }
        #expect(store.lastError == nil)
        #expect(SettingsStore(roots: fx.roots).settings.keepSidebarExpanded)
        store.update { $0.keepSidebarExpanded = false }
        #expect(SettingsStore(roots: fx.roots).settings.keepSidebarExpanded == false)
    }

    @Test func wrongTypeIsReportedNotIgnored() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"keepSidebarExpanded":"yes"}"#.utf8).write(to: url)
        let store = SettingsStore(fileURL: url)
        #expect(store.lastError != nil) // shown as a banner by the app
        #expect(store.settings == AppSettings())
    }

    /// keep expanded × review screen × collapsed by the user → icons only?
    @Test(arguments: [
        (false, false, false, false), (false, true, false, true),
        (true, false, false, false), (true, true, false, false),
        (false, false, true, true), (false, true, true, true),
        (true, false, true, true), (true, true, true, true),
    ])
    func collapseDecision(keep: Bool, screenWantsRoom: Bool, collapsedByUser: Bool, collapsed: Bool) {
        var settings = AppSettings()
        settings.keepSidebarExpanded = keep
        #expect(settings.isSidebarCollapsed(screenWantsRoom: screenWantsRoom, collapsedByUser: collapsedByUser) == collapsed)
    }
}
