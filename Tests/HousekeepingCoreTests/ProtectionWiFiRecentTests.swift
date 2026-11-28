import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Protection · Wi-Fi and recent items")
struct ProtectionWiFiRecentTests {
    static let ports = """

        Hardware Port: Ethernet Adapter (en4)
        Device: en4
        Ethernet Address: 00:00:00:00:00:01

        Hardware Port: Wi-Fi
        Device: en0
        Ethernet Address: 00:00:00:00:00:02
        """

    @Test func parsesNetworksetupOutput() {
        #expect(WiFiScanner.parseHardwarePorts(Self.ports) == "en0")
        #expect(WiFiScanner.parseHardwarePorts("Hardware Port: Ethernet\nDevice: en1\n") == nil)
        #expect(WiFiScanner.parsePreferred("Preferred networks on en0:\n\tHome Net\n\t Cafe \n\tOffice\n") == ["Home Net", " Cafe ", "Office"])
    }

    @Test func securityClassification() {
        #expect(WiFiScanner.classify(cwSecurity: 0).isOpen)
        #expect(WiFiScanner.classify(cwSecurity: 14).isOpen)
        #expect(!WiFiScanner.classify(cwSecurity: 4).isOpen && !WiFiScanner.classify(cwSecurity: 13).isOpen)
        #expect(WiFiScanner.classify(cwSecurity: Int.max) == .unknown)
        #expect(WiFiScanner.classify(securityTypes: "Open").isOpen && !WiFiScanner.classify(securityTypes: "WPA2 Personal").isOpen)
    }

    /// Real (non-fixture) roots with no known-networks plist → names from networksetup, types by position.
    @Test func scanSplitsOpenAndSecure() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let roots = Roots(root: fx.root, home: fx.home, isOverridden: false)
        let runner = RecordingCommandRunner { _, args in
            switch args.first {
            case "-listallhardwareports": CommandResult(status: 0, stdout: Self.ports, stderr: "")
            case "-listpreferredwirelessnetworks": CommandResult(status: 0, stdout: "Preferred networks on en0:\n\tHome\n\tCafe\n\tOffice\n", stderr: "")
            default: CommandResult(status: 1, stdout: "", stderr: "")
            }
        }
        let report = await WiFiScanner(roots: roots, runner: runner, securities: { _ in [4, 0, 9] }).scan()
        #expect(report.device == "en0")
        #expect(report.open.map(\.ssid) == ["Cafe"])
        #expect(report.secure.map(\.ssid) == ["Home", "Office"])
        #expect(runner.calls.allSatisfy { ReadOnlyCommands.isReadOnly($0[0], Array($0.dropFirst())) })

        let mismatched = await WiFiScanner(roots: roots, runner: runner, securities: { _ in [4] }).scan()
        #expect(mismatched.networks.allSatisfy { $0.security == .unknown } && mismatched.note != nil)
    }

    @Test func fixtureRootUsesKnownNetworksPlistOnly() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner()
        let empty = await WiFiScanner(roots: fx.roots, runner: runner, securities: { _ in nil }).scan()
        #expect(empty.networks.isEmpty && empty.note != nil)
        #expect(!runner.calls.contains { $0.contains("-listpreferredwirelessnetworks") }) // never the real Mac's list

        _ = try fx.plist("/Library/Preferences/com.apple.wifi.known-networks.plist", [
            "wifi.network.ssid.Home": ["SSID": Data("Home".utf8), "SupportedSecurityTypes": "WPA2 Personal"],
            "wifi.network.ssid.Airport Free": ["SupportedSecurityTypes": "Open"],
        ])
        let report = await WiFiScanner(roots: fx.roots, runner: runner, securities: { _ in nil }).scan()
        #expect(report.open.map(\.ssid) == ["Airport Free"] && report.secure.map(\.ssid) == ["Home"])
    }

    @Test func removalNeedsOneAdminPromptWithExactArguments() async {
        let step = WiFiScanner.removalStep(device: "en0", ssids: ["Cafe", "Airport Free"])
        let runner = RecordingCommandRunner()
        _ = await SystemChanger(runner: runner, simulate: false).perform(step, confirmed: UserConfirmation())
        #expect(runner.calls == [["/usr/bin/osascript", "-e",
            "do shell script \"/usr/sbin/networksetup -removepreferredwirelessnetwork en0 Cafe; /usr/sbin/networksetup -removepreferredwirelessnetwork en0 'Airport Free'\" with administrator privileges"]])
    }

    // MARK: Recent items

    static func sfl(_ count: Int) throws -> Data {
        let items = (0..<count).map { ["Name": "item \($0)", "uuid": UUID().uuidString] as NSDictionary }
        return try NSKeyedArchiver.archivedData(withRootObject: ["items": items, "properties": [:]] as NSDictionary,
                                                requiringSecureCoding: true)
    }

    @Test func recentListsCountNewestFormatOnly() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let base = "~/Library/Application Support/com.apple.sharedfilelist/"
        try fx.file(base + "com.apple.LSSharedFileList.RecentApplications.sfl3", contents: try Self.sfl(9))
        try fx.file(base + "com.apple.LSSharedFileList.RecentApplications.sfl4", contents: try Self.sfl(3))
        try fx.file(base + "com.apple.LSSharedFileList.RecentDocuments.sfl4", contents: try Self.sfl(2))
        try fx.file(base + "com.apple.LSSharedFileList.ApplicationRecentDocuments/com.inkwell.editor.sfl4", contents: try Self.sfl(4))
        try fx.file(base + "com.apple.LSSharedFileList.FavoriteItems.sfl4", contents: try Self.sfl(5)) // not a recent list
        try fx.file(base + "com.apple.LSSharedFileList.RecentServers.sfl4", contents: Data("garbage".utf8))

        let report = RecentItemsScanner.scan(roots: fx.roots)
        let lists = Dictionary(uniqueKeysWithValues: report.lists.map { ($0.kind, $0) })
        #expect(lists[.applications]?.itemCount == 3 && lists[.applications]?.files.count == 2)
        #expect(lists[.documents]?.itemCount == 6 && lists[.documents]?.countText == "6 items")
        #expect(lists[.servers]?.itemCount == nil && lists[.servers]?.countText == "Couldn't be counted")
        #expect(!report.lists.flatMap(\.files).contains { $0.url.lastPathComponent.contains("FavoriteItems") })
    }

    @Test func emptyAndLockedRecentFolders() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let empty = RecentItemsScanner.scan(roots: fx.roots)
        #expect(empty.lists.count == 3 && empty.lists.allSatisfy { $0.countText == "0 items" && !$0.canSelect })
        try fx.file("~/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.RecentDocuments.sfl4",
                    contents: try Self.sfl(1))
        fx.lock(fx.resolve("~/Library/Application Support/com.apple.sharedfilelist"))
        #expect(RecentItemsScanner.scan(roots: fx.roots).needsFullDiskAccess)
    }

    // MARK: Whole scan

    @Test func protectionScanIsReadOnly() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try ProtectionPermissionsTests.makeDatabases(fx)
        try fx.file("~/Library/Application Support/Firefox/Profiles/x.default/cookies.sqlite", bytes: 10)
        let runner = RecordingCommandRunner()
        let report = await ProtectionScanner(roots: fx.roots, runner: runner, wifiSecurities: { _ in nil }).scan()
        #expect(report.browsers.map(\.browser) == [.firefox])
        #expect(!report.permissions.apps.isEmpty && report.recentItems.lists.count == 3)
        #expect(runner.calls.allSatisfy { ReadOnlyCommands.isReadOnly($0[0], Array($0.dropFirst())) })
        #expect(!runner.calls.contains { ReadOnlyCommands.mayPrompt($0[0], Array($0.dropFirst())) })
    }

    @Test func performanceScanIsReadOnly() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.a.plist", ["Label": "com.vendor.a", "Program": "/opt/a"])
        let runner = RecordingCommandRunner()
        let report = await PerformanceScanner(roots: fx.roots, runner: runner).scan()
        #expect(report.launchItems.items.count == 1)
        #expect(!runner.calls.isEmpty)
        #expect(runner.calls.allSatisfy { ReadOnlyCommands.isReadOnly($0[0], Array($0.dropFirst())) })
        // Nothing that raises a password prompt runs during a scan.
        #expect(!runner.calls.contains { ReadOnlyCommands.mayPrompt($0[0], Array($0.dropFirst())) })
    }
}
