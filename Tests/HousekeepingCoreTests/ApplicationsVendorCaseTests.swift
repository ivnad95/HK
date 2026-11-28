import Foundation
import Testing
@testable import HousekeepingCore

/// Real-app shapes from docs/research/M24/uninstall.md §6 (erikstam's recipes as evidence, Apache-2.0), rebuilt as
/// fixtures: the leftovers Housekeeper missed before M24b, and two that already worked, kept as regression guards.
@Suite("ApplicationsVendorCases")
struct ApplicationsVendorCaseTests {
    func finder(_ fx: Fixture) -> ComponentFinder { ApplicationsIdentityTests.finder(fx) }

    func row(_ components: [AppComponent], _ title: String) throws -> AppComponent {
        try ApplicationsIdentityTests().row(components, title)
    }

    @Test func dropbox() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = "/Applications/Dropbox.app"
        try fx.appBundle(app, bundleID: "com.getdropbox.dropbox")
        try fx.appBundle("\(app)/Contents/Helpers/DropboxMacUpdate.app", bundleID: "com.dropbox.DropboxMacUpdate")
        try fx.file("~/Library/HTTPStorages/com.dropbox.DropboxMacUpdate/h", bytes: 10)
        try fx.file("~/Library/Group Containers/G7HH3F8CAK.com.getdropbox.dropbox.sync/db", bytes: 10)
        let record = fx.appRecord(app, teamID: "G7HH3F8CAK", groups: ["G7HH3F8CAK.com.getdropbox.dropbox.sync"])
        let found = await finder(fx).components(for: record)
        #expect(try row(found, "com.dropbox.DropboxMacUpdate").isRecommended)
        #expect(try row(found, "G7HH3F8CAK.com.getdropbox.dropbox.sync").isRecommended)
        // QuickLook/DropboxQL.qlgenerator is a location gap (§4 item 5), not part of M24b.
    }

    @Test func onePassword() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = "/Applications/1Password.app"
        try fx.appBundle(app, bundleID: "com.1password.1password")
        try fx.appBundle("\(app)/Contents/Library/LoginItems/1Password Launcher.app", bundleID: "com.1password.1password-launcher")
        try fx.file("~/Library/Group Containers/2BUA8C4S2C.com.agilebits/x", bytes: 10)
        try fx.file("~/Library/Application Scripts/com.1password.1password-launcher/s", bytes: 10)
        let record = fx.appRecord(app, teamID: "2BUA8C4S2C", groups: ["2BUA8C4S2C.com.agilebits"])
        let found = await finder(fx).components(for: record)
        #expect(try row(found, "2BUA8C4S2C.com.agilebits").isRecommended)
        #expect(try row(found, "com.1password.1password-launcher").isRecommended)
        // Nothing of it is a leftover while the app is installed.
        let result = await ApplicationsLeftoversTests().scanner(fx, runner: nil).scan()
        let leftovers = result.categories.filter { $0.info.group == LeftoversCatalog.leftovers }.flatMap(\.items)
        #expect(leftovers.isEmpty)
    }

    @Test func displayLink() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = "/Applications/DisplayLink Manager.app"
        try fx.appBundle(app, bundleID: "com.displaylink.DisplayLinkUserAgent")
        try fx.file("~/Library/Group Containers/73YQY62QM3.com.displaylink.DisplayLinkShared/x", bytes: 10)
        _ = try fx.plist("/Library/LaunchAgents/com.displaylink.loginscreen.plist", [
            "Label": "com.displaylink.loginscreen",
            "ProgramArguments": [fx.resolve("\(app)/Contents/MacOS/DisplayLink Manager").path, "--login"]])
        let record = fx.appRecord(app, teamID: "73YQY62QM3", groups: ["73YQY62QM3.com.displaylink.DisplayLinkShared"])
        let found = await finder(fx).components(for: record)
        #expect(try row(found, "73YQY62QM3.com.displaylink.DisplayLinkShared").isRecommended)
        let agent = try row(found, "com.displaylink.loginscreen.plist")
        #expect(agent.match == .program && !agent.canTrash) // root-owned: listed only
    }

    @Test func claudeAndChatGPT() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Claude.app", bundleID: "com.anthropic.claudefordesktop")
        try fx.appBundle("/Applications/ChatGPT.app", bundleID: "com.openai.chat")
        try fx.file("~/Library/Caches/com.anthropic.claudefordesktop.ShipIt/x", bytes: 10)
        try fx.file("~/Library/Group Containers/group.com.openai.chat/x", bytes: 10)
        let claude = await finder(fx).components(for: fx.appRecord("/Applications/Claude.app"))
        #expect(try row(claude, "com.anthropic.claudefordesktop.ShipIt").isRecommended) // dotted child, as before
        let unsigned = await finder(fx).components(for: fx.appRecord("/Applications/ChatGPT.app"))
        #expect(try row(unsigned, "group.com.openai.chat").risk == .review) // known shape, as before
        let signed = await finder(fx).components(for: fx.appRecord("/Applications/ChatGPT.app", teamID: "2DC432GLL2",
                                                                      groups: ["group.com.openai.chat"]))
        #expect(try row(signed, "group.com.openai.chat").isRecommended)
    }

    @Test func googleChrome() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Google Chrome.app", bundleID: "com.google.Chrome",
                         extra: ["CFBundleName": "Chrome", "CFBundleDisplayName": "Google Chrome"])
        try fx.file("~/Library/Application Support/Google/Chrome/Default/History", bytes: 10)
        let found = await finder(fx).components(for: fx.appRecord("/Applications/Google Chrome.app"))
        let chrome = try row(found, "Chrome")
        #expect(chrome.url?.path == fx.resolve("~/Library/Application Support/Google/Chrome").path)
        #expect(chrome.risk == .review && !chrome.isRecommended)
        #expect(!found.contains { $0.url?.path == fx.resolve("~/Library/Application Support/Google").path })
    }
}
