import Foundation
import os

/// Output of an external command.
public struct CommandResult: Sendable, Equatable {
    public let status: Int32
    public let stdout: String
    public let stderr: String

    public init(status: Int32, stdout: String, stderr: String) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }

    public var succeeded: Bool { status == 0 }
}

public enum CommandError: Error, Sendable, CustomStringConvertible {
    case launchFailed(String)
    case failed(CommandResult)

    public var description: String {
        switch self {
        case .launchFailed(let message): "Couldn't start the command: \(message)"
        case .failed(let result): result.stderr.isEmpty ? "The command failed (status \(result.status))." : result.stderr
        }
    }
}

/// The seam for every external command (`pkgutil`, `brew`, `launchctl`, `tccutil`, `osascript`, …).
///
/// Rules:
/// - Read-only commands (listing, querying) may run during scans.
/// - Commands that change the system run **only on an explicit user click** in the app.
/// - Tests and development use a stub (see `RecordingCommandRunner` in the test target); they never
///   run a mutating command for real.
public protocol CommandRunning: Sendable {
    func run(_ executable: String, _ arguments: [String]) async throws(CommandError) -> CommandResult
}

/// Runs a command with `Process`; no shell, arguments passed verbatim.
public struct ProcessCommandRunner: CommandRunning {
    public init() {}

    public func run(_ executable: String, _ arguments: [String]) async throws(CommandError) -> CommandResult {
        let result: Result<CommandResult, CommandError> = await runBlocking {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let out = Pipe()
            let err = Pipe()
            process.standardOutput = out
            process.standardError = err
            do {
                try process.run()
            } catch {
                return .failure(.launchFailed(error.localizedDescription))
            }
            // Read both pipes before waiting, stderr on a second queue, so neither full pipe can block the child (M22 D27).
            let errReader = err.fileHandleForReading
            let stderrData = OSAllocatedUnfairLock(initialState: Data())
            let readingStderr = DispatchGroup()
            DispatchQueue.global(qos: .userInitiated).async(group: readingStderr) {
                let data = errReader.readDataToEndOfFile()
                stderrData.withLock { $0 = data }
            }
            let stdout = out.fileHandleForReading.readDataToEndOfFile()
            readingStderr.wait()
            let stderr = stderrData.withLock { $0 }
            process.waitUntilExit()
            return .success(CommandResult(status: process.terminationStatus,
                                          stdout: String(decoding: stdout, as: UTF8.self),
                                          stderr: String(decoding: stderr, as: UTF8.self)))
        }
        return try result.get()
    }
}
