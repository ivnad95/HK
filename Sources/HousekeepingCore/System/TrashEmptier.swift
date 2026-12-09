import Foundation

/// M24: emptying the Trash from the sidebar. Housekeeper itself still deletes nothing: it asks Finder, which empties
/// the Trash on every disk the way its own menu does, and reports what stopped it. Runs only after the Empty Trash
/// confirm sheet (one click, one sheet; never during a scan or a clean).
///
/// `osascript` runs as a separate process, like the administrator commands (see the entitlements note): Housekeeper
/// sends no Apple events itself. The first time, macOS asks whether Housekeeper may control Finder.
public enum TrashEmptier {
    /// Finder answers when it's done; a big Trash takes longer than the default Apple event timeout (two minutes).
    public static let command = SystemCommand(AdministratorScript.osascript, [
        "-e", "with timeout of 1800 seconds",
        "-e", "tell application \"Finder\" to empty trash",
        "-e", "end timeout",
    ])

    public enum Outcome: Sendable, Equatable {
        case emptied
        case failed(String)
    }

#if HOUSEKEEPER_DEV
    /// A fixture root (HK_ROOT) stands in for the Mac, but Finder knows only the real Trash: never ask it from one.
    /// Dev builds only: a release build never reads HK_ROOT (`Roots.fromEnvironment`), so the guard has nothing to do there.
    static let fixtureRoot = "Development root: Finder isn't asked to empty the real \(TrashWording.name)."
#endif

    public static func empty(roots: Roots, using runner: any CommandRunning) async -> Outcome {
#if HOUSEKEEPER_DEV
        guard !roots.isOverridden else { return .failed(fixtureRoot) }
#endif
        do {
            let result = try await runner.run(command.executable, command.arguments)
            return result.succeeded ? .emptied : .failed(reason(result.stderr))
        } catch {
            return .failed(reason(error.description))
        }
    }

    static let inFinder = "empty the \(TrashWording.name) in Finder"

    /// Finder's errors in plain words, with the next step.
    static func reason(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("-1743") || lower.contains("not authorized") {
            return "macOS didn't let HouseKeeper ask Finder. Allow it under Privacy & Security › Automation, or \(inFinder)."
        }
        if lower.contains("-1712") || lower.contains("timed out") {
            return "Finder is still emptying the \(TrashWording.name). The sidebar follows when it's done."
        }
        if lower.contains("in use") || lower.contains("(-47)") {
            return "Something in the \(TrashWording.name) is in use. Quit the app using it and try again, or \(inFinder)."
        }
        guard !trimmed.isEmpty else { return "Finder couldn't empty the \(TrashWording.name)." }
        return "Finder couldn't empty the \(TrashWording.name): " + finderMessage(trimmed)
    }

    /// "execution error: Finder got an error: something odd. (-10000)" → "something odd."
    static func finderMessage(_ text: String) -> String {
        var message = text
        for prefix in ["execution error: ", "Finder got an error: "] {
            if let range = message.range(of: prefix) { message = String(message[range.upperBound...]) }
        }
        if let code = message.range(of: #" \(-?\d+\)$"#, options: .regularExpression) { message.removeSubrange(code) }
        return message
    }
}
