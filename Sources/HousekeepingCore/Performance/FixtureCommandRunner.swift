import Foundation

extension Roots {
    /// The runner for read-only commands during scans: `commands`, or in development builds under a fixture root
    /// the fixture's recorded answers (`FixtureCommandRunner`), so fixture runs never read the real Mac.
    public func readOnlyRunner(_ commands: any CommandRunning) -> any CommandRunning {
#if HOUSEKEEPER_DEV
        if isOverridden { return FixtureCommandRunner(roots: self) }
#endif
        return commands
    }
}

#if HOUSEKEEPER_DEV
/// Development builds only. Aid for HK_ROOT runs: answers *read-only* commands from text files inside the
/// fixture (`$HK_ROOT/.hk-commands/<tool> <args>.txt`, with `/` written as `_`) and refuses
/// everything else, so fixture screenshots never show or touch the real Mac.
public struct FixtureCommandRunner: CommandRunning {
    public let folder: URL

    public init(roots: Roots) {
        folder = roots.root.appendingPathComponent(".hk-commands")
    }

    public static func fileName(_ executable: String, _ arguments: [String]) -> String {
        ([(executable as NSString).lastPathComponent] + arguments).joined(separator: " ")
            .replacingOccurrences(of: "/", with: "_") + ".txt"
    }

    public func run(_ executable: String, _ arguments: [String]) async throws(CommandError) -> CommandResult {
        guard ReadOnlyCommands.isReadOnly(executable, arguments) else {
            return CommandResult(status: 1, stdout: "", stderr: "Refused in a development root: not a read-only command.")
        }
        let url = folder.appendingPathComponent(Self.fileName(executable, arguments))
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return CommandResult(status: 1, stdout: "", stderr: "No fixture output for \(Self.fileName(executable, arguments)).")
        }
        return CommandResult(status: 0, stdout: text, stderr: "")
    }
}
#endif
