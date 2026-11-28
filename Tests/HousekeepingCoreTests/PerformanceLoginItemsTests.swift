import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Performance · login items")
struct PerformanceLoginItemsTests {
    static let dump = """
        ========================
         Records for UID 0 : FFFFEEEE-DDDD-CCCC-BBBB-AAAA00000000
        ========================
         #1:
                         UUID: 00000000-0000-0000-0000-000000000001
                         Name: Root Thing
                         Type: login item (0x4)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 2.com.vendor.root

        ========================
         Records for UID 501 : DDB14683-A136-4BB5-9465-DE49CFA047C5
        ========================

         ServiceManagement migrated: true

         #1:
                         UUID: 11111111-0000-0000-0000-000000000001
                         Name: Tunebox Helper
               Developer Name: Tunebox Ltd
              Team Identifier: ABCDE12345
                         Type: login item (0x4)
                        Flags: [  ] (0)
                  Disposition: [enabled, allowed, not notified] (0x3)
                   Identifier: 2.com.tunebox.helper
                          URL: Contents/Library/LoginItems/Tunebox Helper.app
            Bundle Identifier: com.tunebox.helper
            Parent Identifier: com.tunebox.player

         #2:
                         UUID: 11111111-0000-0000-0000-000000000002
                         Name: Old VPN
                         Type: legacy agent (0x10008)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 8.com.oldvpn.agent

         #3:
                         UUID: 11111111-0000-0000-0000-000000000003
                         Name: Sync Agent
               Developer Name: Inkwell
                         Type: agent (0x8)
                  Disposition: [enabled, disallowed, notified] (0x9)
                   Identifier: 8.com.inkwell.sync
              Executable Path: /Applications/Inkwell.app/Contents/MacOS/sync

         #4:
                         UUID: 11111111-0000-0000-0000-000000000004
                         Name: Apple Thing
                         Type: login item (0x4)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 2.com.apple.something
        """

    @Test func parsesOnlyThisUsersThirdPartyLoginAndAppItems() throws {
        let items = LoginItemsReader.parse(Self.dump, uid: 501)
        #expect(items.map(\.name) == ["Sync Agent", "Tunebox Helper"])
        let helper = try #require(items.first { $0.name == "Tunebox Helper" })
        #expect(helper.kind == .loginItem && helper.isOn && helper.teamID == "ABCDE12345" && helper.developer == "Tunebox Ltd")
        #expect(helper.bundleID == "com.tunebox.helper")
        let sync = try #require(items.first { $0.name == "Sync Agent" })
        #expect(sync.kind == .appBackgroundItem && sync.isEnabled && !sync.isAllowed && !sync.isOn)
        #expect(sync.executablePath == "/Applications/Inkwell.app/Contents/MacOS/sync")
    }

    @Test func readsThroughTheRunnerReadOnly() async {
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 0, stdout: Self.dump, stderr: "") }
        guard case .loaded(let items) = await LoginItemsReader.read(runner: runner, uid: 501) else {
            Issue.record("expected items"); return
        }
        #expect(items.count == 2)
        #expect(runner.calls == [["/usr/bin/sfltool", "dumpbtm"]])
        #expect(ReadOnlyCommands.isReadOnly("/usr/bin/sfltool", ["dumpbtm"]))
    }

    @Test func failureIsExplainedNotThrown() async {
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "requires root") }
        guard case .unavailable(let message) = await LoginItemsReader.read(runner: runner, uid: 501) else {
            Issue.record("expected unavailable"); return
        }
        #expect(message == "requires root")
    }

    @Test func typePrefixIsStripped() {
        #expect(LoginItemsReader.stripTypePrefix("16.com.vendor.app") == "com.vendor.app")
        #expect(LoginItemsReader.stripTypePrefix("com.vendor.app") == "com.vendor.app")
    }

    @Test func fixtureRunnerAnswersReadOnlyAndRefusesTheRest() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/.hk-commands/sfltool dumpbtm.txt", contents: Data(Self.dump.utf8))
        let runner = FixtureCommandRunner(roots: fx.roots)
        #expect(try await runner.run("/usr/bin/sfltool", ["dumpbtm"]).stdout == Self.dump)
        #expect(try await runner.run("/bin/launchctl", ["print", "system"]).status == 1) // no file → failure
        let refused = try await runner.run("/usr/bin/tccutil", ["reset", "All", "com.example"])
        #expect(refused.status == 1 && refused.stderr.contains("Refused"))
        #expect(FixtureCommandRunner.fileName("/bin/launchctl", ["print-disabled", "gui/501"]) == "launchctl print-disabled gui_501.txt")
    }
}
