import Foundation
import os

private let changeLog = Logger(subsystem: "app.housekeeping.core", category: "system-change")

/// One external command, as an executable plus verbatim arguments (no shell).
public struct SystemCommand: Sendable, Hashable, CustomStringConvertible {
    public let executable: String
    public let arguments: [String]

    public init(_ executable: String, _ arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }

    /// The command as one shell-quoted line (confirmation sheets, admin scripts).
    public var shellLine: String { ([executable] + arguments).map(SystemCommandQuoting.quote).joined(separator: " ") }
    public var description: String { shellLine }
}

/// A step that changes the system: run as the user, or run several commands as administrator
/// behind one password prompt (`osascript … with administrator privileges`; no helper in v1).
public enum SystemStep: Sendable, Hashable {
    case user(SystemCommand)
    case admin([SystemCommand])

    public var needsAdmin: Bool { if case .admin = self { true } else { false } }

    /// The commands as the user reads them in a confirmation sheet.
    public var commands: [SystemCommand] {
        switch self {
        case .user(let command): [command]
        case .admin(let commands): commands
        }
    }

    /// The exact invocation handed to the command runner.
    public var invocation: SystemCommand {
        switch self {
        case .user(let command): command
        case .admin(let commands): AdministratorScript.wrap(commands)
        }
    }
}

/// Proof that the user clicked a confirm button. Only confirmation handlers in the app create one;
/// every function that changes the system requires it.
public struct UserConfirmation: Sendable {
    public let date: Date
    public init(date: Date = Date()) { self.date = date }
}

public enum StepOutcome: Sendable, Equatable {
    case succeeded(String)
    case failed(String)
    /// The administrator prompt was cancelled.
    case cancelled
#if HOUSEKEEPER_DEV
    /// Development builds under a fixture root: logged, not run.
    case simulated(String)
#endif
    /// A precondition failed at click time (e.g. Mail is running); nothing ran.
    case blocked(String)

    public var isSuccess: Bool {
        switch self {
        case .succeeded: return true
#if HOUSEKEEPER_DEV
        case .simulated: return true
#endif
        default: return false
        }
    }

    public var message: String {
        switch self {
        case .succeeded(let text), .failed(let text), .blocked(let text): return text
        case .cancelled: return "Cancelled at the administrator prompt."
#if HOUSEKEEPER_DEV
        case .simulated(let text): return text
#endif
        }
    }
}

/// The only way M5 runs a command that changes the system. Requires a `UserConfirmation`.
/// Development builds add `simulate` (set whenever a fixture root is active): nothing is executed, the step is
/// logged and reported as simulated, so development never touches the real Mac. Release builds have no such mode.
public struct SystemChanger: Sendable {
    public let runner: any CommandRunning
    /// M8: when Housekeeper's helper is on, the steps it knows run through it instead of the password prompt.
    public let helper: HelperRoute?
#if HOUSEKEEPER_DEV
    public let simulate: Bool

    public init(runner: any CommandRunning, simulate: Bool, helper: HelperRoute? = nil) {
        self.runner = runner
        self.simulate = simulate
        self.helper = helper
    }
#endif

    /// The app's changer. Steps run for real, on a user click; in development builds under a fixture root
    /// they're simulated instead.
    public init(runner: any CommandRunning, roots: Roots, helper: HelperRoute? = nil) {
        self.runner = runner
        self.helper = helper
#if HOUSEKEEPER_DEV
        simulate = roots.isOverridden
#endif
    }

    /// True when `step` would run through the helper (no administrator prompt).
    public func runsThroughHelper(_ step: SystemStep) -> Bool {
        helper?.isAvailable == true && HelperOperation.operations(for: step) != nil
    }

    public func perform(_ step: SystemStep, confirmed: UserConfirmation) async -> StepOutcome {
        let line = step.commands.map(\.shellLine).joined(separator: "; ")
#if HOUSEKEEPER_DEV
        if simulate {
            changeLog.notice("simulated (development root): \(line, privacy: .public)")
            return .simulated("Simulated: \(line)")
        }
#endif
        if let route = helper?.current, let operations = HelperOperation.operations(for: step) {
            changeLog.notice("running on user click through the helper: \(line, privacy: .public)")
            return await HelperSteps.perform(operations, via: route)
        }
        changeLog.notice("running on user click: \(line, privacy: .public)")
        let invocation = step.invocation
        do {
            let result = try await runner.run(invocation.executable, invocation.arguments)
            if result.succeeded { return .succeeded(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if step.needsAdmin, result.stderr.contains("(-128)") { return .cancelled }
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            changeLog.error("command failed (\(result.status)): \(message, privacy: .public)")
            return .failed(message.isEmpty ? "The command failed (status \(result.status))." : message)
        } catch {
            changeLog.error("command could not start: \(error.description, privacy: .public)")
            return .failed(error.description)
        }
    }
}

/// Every read-only command M5 runs. Tests check that scans call nothing else.
public enum ReadOnlyCommands {
    /// Read-only, but macOS asks for an administrator password first, so it only runs on a click
    /// ("Show Login Items"), never during a scan.
    public static func mayPrompt(_ executable: String, _ arguments: [String]) -> Bool {
        executable == "/usr/bin/sfltool"
    }

    public static func isReadOnly(_ executable: String, _ arguments: [String]) -> Bool {
        switch (executable, arguments.first) {
        case ("/bin/launchctl", "print"), ("/bin/launchctl", "print-disabled"): true
        case ("/usr/bin/tmutil", "listlocalsnapshots"): true
        case ("/usr/bin/sfltool", "dumpbtm"): true
        // M24b: the selected Xcode's simctl, through /var/db/xcode_select_link (never xcrun).
        case (let tool, "list") where tool.hasSuffix("/usr/bin/simctl"): true
        case ("/usr/sbin/networksetup", "-listallhardwareports"),
             ("/usr/sbin/networksetup", "-listpreferredwirelessnetworks"): true
        default: false
        }
    }
}
