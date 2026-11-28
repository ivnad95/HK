import Foundation
import Testing
@testable import HousekeepingCore

/// Test double for `CommandRunning`: records calls and returns canned results. Never executes anything.
final class RecordingCommandRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []
    private let responder: @Sendable (String, [String]) -> CommandResult

    init(_ responder: @escaping @Sendable (String, [String]) -> CommandResult = { _, _ in
        CommandResult(status: 0, stdout: "", stderr: "")
    }) {
        self.responder = responder
    }

    var calls: [[String]] { lock.withLock { recorded } }

    func run(_ executable: String, _ arguments: [String]) async throws(CommandError) -> CommandResult {
        lock.withLock { recorded.append([executable] + arguments) }
        return responder(executable, arguments)
    }
}

@Suite("CommandRunner")
struct CommandRunnerTests {
    @Test func processRunnerCapturesOutputAndStatus() async throws {
        let runner = ProcessCommandRunner()
        let ok = try await runner.run("/bin/echo", ["hello", "world"])
        #expect(ok.succeeded && ok.stdout == "hello world\n")
        let failing = try await runner.run("/usr/bin/false", [])
        #expect(failing.status != 0)
        await #expect(throws: CommandError.self) { try await runner.run("/nonexistent/tool", []) }
    }

    /// M22 D27: a child that fills the stderr pipe before closing stdout still finishes (it used to block forever).
    @Test(.timeLimit(.minutes(1))) func chattyStderrDoesntHang() async throws {
        let result = try await ProcessCommandRunner().run("/bin/sh", ["-c", "head -c 1048576 /dev/zero >&2; echo done"])
        #expect(result.stdout == "done\n" && result.stderr.utf8.count == 1_048_576)
    }

    @Test func recordingRunnerNeverExecutes() async throws {
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 0, stdout: "stub", stderr: "") }
        let result = try await runner.run("/usr/bin/tccutil", ["reset", "All", "com.example"])
        #expect(result.stdout == "stub")
        #expect(runner.calls == [["/usr/bin/tccutil", "reset", "All", "com.example"]])
    }
}
