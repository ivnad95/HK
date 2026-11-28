import Foundation

/// The one builder for commands that run as administrator: `osascript -e 'do shell script "…" with administrator
/// privileges'`, one password prompt for several commands (no privileged helper in v1). Building runs nothing; the
/// command runs only from an explicit user click (`SystemChanger`, `PackageReceipts.forget`).
///
/// Two layers of quoting, so no word can break out:
/// 1. Shell: each word is POSIX single-quoted unless it is plainly safe (`SystemCommandQuoting.quote`). `/bin/sh`
///    then sees one literal word: `;`, `&&`, `|`, `$()`, backticks, globs, `~`, `#`, quotes and newlines lose their
///    meaning.
/// 2. AppleScript: the shell line becomes a string literal with `\` → `\\` and `"` → `\"`. AppleScript keeps every
///    other character literally inside a string (returns, tabs, curly quotes, `¬`, `«»`), so the literal ends exactly
///    at its closing quote.
/// Both layers escape per Unicode scalar. String search compares grapheme clusters, and it would miss a quote that a
/// combining mark follows (`'` + U+0301), while the shell and AppleScript still see a quote there.
///
/// Refused (nil): an executable that isn't an absolute path (no PATH lookup as root, no `NAME=value` read as an
/// assignment), and any NUL character (a program can't receive it; `Process` raises an exception on it).
/// Note: `Process` hands every argument over in decomposed form (NFD), so "Café" reaches the program as "Cafe" + U+0301.
/// That is true of every command the app runs. Canonical decomposition never produces a quote or a backslash.
public enum AdministratorScript {
    public static let osascript = "/usr/bin/osascript"

    /// How the commands are joined in the shell line.
    public enum Chain: String, Sendable {
        /// `a; b`: run every command even if one fails (`bootout` of a job that isn't loaded mustn't stop `disable`).
        case sequence = "; "
        /// `a && b`: stop at the first failure (forgetting package receipts).
        case allOrNothing = " && "
    }

    /// The builder. Nil when a command can't be passed safely (see above); nothing is ever "cleaned up" into a
    /// different command.
    public static func command(_ commands: [SystemCommand], chain: Chain) -> SystemCommand? {
        guard commands.allSatisfy(isPassable) else { return nil }
        let shell = commands.map(\.shellLine).joined(separator: chain.rawValue)
        return SystemCommand(osascript, ["-e", "do shell script \(appleScriptString(shell)) with administrator privileges"])
    }

    /// `osascript -e 'do shell script "<a>; <b>" with administrator privileges'`. A command the builder refuses becomes
    /// `refusal`, which runs nothing and fails with a message.
    public static func wrap(_ commands: [SystemCommand]) -> SystemCommand {
        command(commands, chain: .sequence) ?? refusal
    }

    /// An AppleScript that only raises an error (no shell, no prompt), so the click reports a failure.
    public static let refusal = SystemCommand(osascript, ["-e",
        #"error "Housekeeper didn't run this command: one of its arguments can't be passed safely.""#])

    /// `text` as an AppleScript string literal, quotes included. Escapes per Unicode scalar: Foundation's
    /// `replacingOccurrences` compares grapheme clusters, so it skips a `"` or `\` that a combining mark follows.
    static func appleScriptString(_ text: String) -> String {
        var literal = String.UnicodeScalarView()
        literal.append("\"")
        for scalar in text.unicodeScalars {
            if scalar == "\\" || scalar == "\"" { literal.append("\\") }
            literal.append(scalar)
        }
        literal.append("\"")
        return String(literal)
    }

    static func isPassable(_ command: SystemCommand) -> Bool {
        command.executable.hasPrefix("/")
            && !([command.executable] + command.arguments).contains { $0.unicodeScalars.contains("\0") }
    }
}

enum SystemCommandQuoting {
    private static let safe = CharacterSet(charactersIn:
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./=:@%+,")

    /// POSIX single-quoting, only when needed. Inside single quotes the shell interprets nothing; a `'` in the word is
    /// written as `'\''` (close, escaped quote, reopen). Per Unicode scalar, like `appleScriptString`: a `'` followed
    /// by a combining mark must not slip through unescaped (the shell reads bytes, not grapheme clusters).
    static func quote(_ word: String) -> String {
        if !word.isEmpty, word.unicodeScalars.allSatisfy({ safe.contains($0) }) { return word }
        var quoted = String.UnicodeScalarView()
        quoted.append("'")
        for scalar in word.unicodeScalars {
            if scalar == "'" { quoted.append(contentsOf: "'\\''".unicodeScalars) } else { quoted.append(scalar) }
        }
        quoted.append("'")
        return String(quoted)
    }
}
