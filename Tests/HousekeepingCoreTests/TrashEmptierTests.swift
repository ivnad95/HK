import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Empty Trash")
struct TrashEmptierTests {
    let real = Roots(root: URL(fileURLWithPath: "/"), home: URL(fileURLWithPath: "/Users/someone"), isOverridden: false)
    let development = Roots(root: URL(fileURLWithPath: "/tmp/hk-fixture"), home: URL(fileURLWithPath: "/tmp/hk-fixture/Users/someone"), isOverridden: true)

    @Test func asksFinderThroughOsascriptWithoutAShell() {
        let command = TrashEmptier.command
        #expect(command.executable == "/usr/bin/osascript")
        #expect(command.arguments == ["-e", "with timeout of 1800 seconds",
                                     "-e", "tell application \"Finder\" to empty trash",
                                     "-e", "end timeout"])
    }

    @Test func runsTheCommandOnceAndReportsSuccess() async {
        let runner = RecordingCommandRunner()
        let outcome = await TrashEmptier.empty(roots: real, using: runner)
        #expect(outcome == .emptied)
        #expect(runner.calls == [[TrashEmptier.command.executable] + TrashEmptier.command.arguments])
    }

    @Test(arguments: [
        ("execution error: Not authorized to send Apple events to Finder. (-1743)", "Automation"),
        ("execution error: Finder got an error: AppleEvent timed out. (-1712)", "still emptying"),
        ("execution error: Finder got an error: The operation can’t be completed because “a.txt” is in use. (-47)", "in use"),
        ("execution error: Finder got an error: something odd. (-10000)", "Finder couldn't empty the \(TrashWording.name): something odd."),
        ("", "Finder couldn't empty the \(TrashWording.name)."),
    ])
    func explainsFinderErrorsInPlainWords(stderr: String, expected: String) async {
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: stderr) }
        let outcome = await TrashEmptier.empty(roots: real, using: runner)
        guard case .failed(let reason) = outcome else {
            Issue.record("expected a failure, got \(outcome)")
            return
        }
        #expect(reason.contains(expected), "\(reason)")
    }

#if HOUSEKEEPER_DEV
    /// The fixture's Trash is a folder; Finder would empty the real one. Nothing runs under a fixture root.
    @Test func neverAsksFinderFromAFixtureRoot() async {
        let runner = RecordingCommandRunner()
        let outcome = await TrashEmptier.empty(roots: development, using: runner)
        #expect(outcome == .failed(TrashEmptier.fixtureRoot))
        #expect(runner.calls.isEmpty)
    }
#endif

    @Test func aLaunchFailureReadsAsOne() {
        #expect(TrashEmptier.reason("Couldn't start the command: no such file").contains("Couldn't start the command"))
    }
}
