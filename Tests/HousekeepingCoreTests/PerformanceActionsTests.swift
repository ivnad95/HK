import Foundation
import Testing
@testable import HousekeepingCore

/// Disable / enable / remove on fixture launch items. Commands go to a recording stub; Remove moves
/// the fixture plist to the real Trash and the test puts it back with Undo.
@Suite("Performance · launch item actions", .serialized)
struct PerformanceActionsTests {
    func item(_ fx: Fixture, kind: LaunchItemKind, label: String = "com.vendor.agent", loaded: Bool = true) throws -> LaunchItem {
        let folder = kind.url(in: fx.roots)
        let plist = try fx.plist(folder.appendingPathComponent("\(label).plist").path.replacingOccurrences(of: fx.root.path, with: ""),
                                 ["Label": label, "Program": "/opt/agent"])
        return LaunchItem(plistURL: plist, allowedRoot: folder, kind: kind, label: label, target: .binary("/opt/agent"),
                          targetExists: false, signing: .missing, runAtLoad: true, keepAlive: false, isDisabled: false,
                          isLoaded: loaded, pid: nil, ownerName: nil, problem: nil, usesAppleStyleName: false,
                          canRemove: kind == .userAgent)
    }

    func actions(_ fx: Fixture, _ runner: RecordingCommandRunner, simulate: Bool = false) -> LaunchItemActions {
        let trash = TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                                 ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")))
        return LaunchItemActions(changer: SystemChanger(runner: runner, simulate: simulate), trash: trash, uid: 501)
    }

    @Test func disableUserAgentBootsOutThenDisables() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner()
        let outcome = await actions(fx, runner).perform(.disable, on: try item(fx, kind: .userAgent), confirmed: UserConfirmation())
        #expect(outcome.succeeded)
        #expect(runner.calls == [["/bin/launchctl", "bootout", "gui/501/com.vendor.agent"],
                                 ["/bin/launchctl", "disable", "gui/501/com.vendor.agent"]])
        #expect(FileManager.default.fileExists(atPath: fx.resolve("~/Library/LaunchAgents/com.vendor.agent.plist").path))
    }

    @Test func bootoutOfAnUnloadedJobDoesntStopDisable() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner { _, args in
            args.first == "bootout" ? CommandResult(status: 3, stdout: "", stderr: "Boot-out failed: 3: No such process")
                : CommandResult(status: 0, stdout: "", stderr: "")
        }
        let outcome = await actions(fx, runner).perform(.disable, on: try item(fx, kind: .globalAgent), confirmed: UserConfirmation())
        #expect(outcome.succeeded)
        #expect(runner.calls.map { $0[1] } == ["bootout", "disable"])
    }

    @Test func daemonsUseOneAdministratorPrompt() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner()
        let daemon = try item(fx, kind: .daemon, label: "com.vendor.helper")
        _ = await actions(fx, runner).perform(.disable, on: daemon, confirmed: UserConfirmation())
        var disabled = daemon
        disabled.isDisabled = true
        _ = await actions(fx, runner).perform(.enable, on: disabled, confirmed: UserConfirmation())
        #expect(runner.calls == [
            ["/usr/bin/osascript", "-e", "do shell script \"/bin/launchctl bootout system/com.vendor.helper; /bin/launchctl disable system/com.vendor.helper\" with administrator privileges"],
            ["/usr/bin/osascript", "-e", "do shell script \"/bin/launchctl enable system/com.vendor.helper\" with administrator privileges"],
        ])
    }

    @Test func removeIsRefusedForRootOwnedFolders() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner()
        for kind in [LaunchItemKind.globalAgent, .daemon] {
            let target = try item(fx, kind: kind)
            let outcome = await actions(fx, runner).perform(.remove, on: target, confirmed: UserConfirmation())
            #expect(!outcome.succeeded && outcome.trash == nil)
            #expect(FileManager.default.fileExists(atPath: target.plistURL.path))
        }
        #expect(runner.calls.isEmpty)
    }

    @Test func removeBootsOutAndTrashesWithUndo() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner()
        let service = actions(fx, runner)
        let target = try item(fx, kind: .userAgent)
        let outcome = await service.perform(.remove, on: target, confirmed: UserConfirmation())
        #expect(runner.calls == [["/bin/launchctl", "bootout", "gui/501/com.vendor.agent"]])
        let moved = try #require(outcome.trash)
        #expect(outcome.succeeded && moved.moved.count == 1)
        #expect(!FileManager.default.fileExists(atPath: target.plistURL.path))
        #expect(service.trash.ledger.all.count == 1)

        let undo = service.trash.undo(batch: moved.batch)
        #expect(undo.restored.count == 1 && undo.failures.isEmpty)
        #expect(FileManager.default.fileExists(atPath: target.plistURL.path))
    }

    @Test func simulatedRemoveRunsNoCommandButStillUsesTheTrashLedger() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner()
        let service = actions(fx, runner, simulate: true)
        let outcome = await service.perform(.remove, on: try item(fx, kind: .userAgent), confirmed: UserConfirmation())
        #expect(runner.calls.isEmpty)
        let moved = try #require(outcome.trash)
        #expect(moved.moved.count == 1)
        #expect(service.trash.undo(batch: moved.batch).restored.count == 1)
    }

    @Test func availability() throws {
        let fx = try Fixture(); defer { fx.remove() }
        var agent = try item(fx, kind: .userAgent)
        #expect(LaunchItemActions.isAvailable(.disable, for: agent) && !LaunchItemActions.isAvailable(.enable, for: agent))
        agent.isDisabled = true
        #expect(!LaunchItemActions.isAvailable(.disable, for: agent) && LaunchItemActions.isAvailable(.enable, for: agent))
        #expect(LaunchItemActions.isAvailable(.remove, for: agent))
        #expect(!LaunchItemActions.isAvailable(.remove, for: try item(fx, kind: .daemon)))
        #expect(LaunchItemActions.steps(.remove, for: try item(fx, kind: .userAgent, loaded: false), uid: 501).isEmpty)
    }
}
