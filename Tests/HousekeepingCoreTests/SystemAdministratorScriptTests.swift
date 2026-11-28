import Foundation
import Testing
@testable import HousekeepingCore

/// Strict inverses of the builder's two layers, used to prove a round trip. Anything the builder never emits
/// (an unexpected escape, a shell-active character outside single quotes) makes them return nil.
enum AdminScriptDecoder {
    static let prefix = "do shell script "
    static let suffix = " with administrator privileges"

    /// The AppleScript string literal inside `osascript -e …`.
    static func literal(_ command: SystemCommand) -> String? {
        guard command.executable == AdministratorScript.osascript, command.arguments.count == 2,
              command.arguments[0] == "-e" else { return nil }
        let script = command.arguments[1]
        guard script.hasPrefix(prefix), script.hasSuffix(suffix) else { return nil }
        return String(script.dropFirst(prefix.count).dropLast(suffix.count))
    }

    /// AppleScript string literal → text. Only `\\` and `\"` escapes; an unescaped `"` must close the literal.
    static func appleScriptText(_ literal: String) -> String? {
        let scalars = Array(literal.unicodeScalars)
        guard scalars.count >= 2, scalars.first == "\"", scalars.last == "\"" else { return nil }
        var text = String.UnicodeScalarView()
        var index = 1
        while index < scalars.count - 1 {
            let scalar = scalars[index]
            if scalar == "\"" { return nil } // the literal would end early
            if scalar == "\\" {
                guard index + 1 < scalars.count - 1, scalars[index + 1] == "\\" || scalars[index + 1] == "\"" else { return nil }
                text.append(scalars[index + 1])
                index += 2
            } else {
                text.append(scalar)
                index += 1
            }
        }
        return String(text)
    }

    static let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./=:@%+,".unicodeScalars)

    /// Shell line → commands and the separators between them, for the only grammar the builder emits: words of safe
    /// characters, `'…'` segments and `\'`, separated by one space; commands joined by `; ` or ` && `.
    static func shellCommands(_ line: String) -> (commands: [[String]], separators: [String])? {
        let s = Array(line.unicodeScalars)
        var commands: [[String]] = [], separators: [String] = [], words: [String] = []
        var word = String.UnicodeScalarView(), inWord = false
        func endWord() { if inWord { words.append(String(word)); word = .init(); inWord = false } }
        var i = 0
        while i < s.count {
            let c = s[i]
            if c == "'" {
                inWord = true
                i += 1
                while i < s.count, s[i] != "'" { word.append(s[i]); i += 1 }
                guard i < s.count else { return nil }
                i += 1
            } else if c == "\\" {
                guard i + 1 < s.count, s[i + 1] == "'" else { return nil }
                word.append("'"); inWord = true; i += 2
            } else if c == ";" {
                guard i + 1 < s.count, s[i + 1] == " " else { return nil }
                endWord(); commands.append(words); words = []; separators.append("; "); i += 2
            } else if c == " " {
                if i + 3 < s.count, s[i + 1] == "&", s[i + 2] == "&", s[i + 3] == " " {
                    endWord(); commands.append(words); words = []; separators.append(" && "); i += 4
                } else {
                    guard inWord else { return nil } // never two spaces in a row
                    endWord(); i += 1
                }
            } else if safe.contains(c) {
                word.append(c); inWord = true; i += 1
            } else {
                return nil // shell-active outside quotes
            }
        }
        endWord()
        commands.append(words)
        return (commands, separators)
    }

    /// Both layers at once.
    static func decode(_ command: SystemCommand) -> (commands: [[String]], separators: [String])? {
        literal(command).flatMap(appleScriptText).flatMap(shellCommands)
    }
}

/// Words that try to escape one layer or the other. `canary` is a fixture path that exists only if one did.
func hostileWords(canary: String) -> [String] {
    let touch = "touch \(canary)"
    return [
        "\"", "'", "\\", "\\\"", "\\\\\"", "'\\''", "a b", "", "--", "-e", "a\\", "\\n", "\\\\",
        "; \(touch)", "&& \(touch)", "| \(touch)", "$(\(touch))", "`\(touch)`", "${IFS}touch${IFS}\(canary)",
        "$HOME", "~", "*", "#x", "!!", "a=b", "<x", ">\(canary)",
        "\n\(touch)\n", "\r\(touch)", "\ttab",
        "\" & (do shell script \"\(touch)\") & \"",
        "\\\" & (do shell script \\\"\(touch)\\\") & \\\"",
        "“ & (do shell script “\(touch)”) & ”",
        "' ; \(touch) ; '",
        // A quote followed by a combining mark is one grapheme cluster: string search treats it as "not a quote".
        "x'\u{301};\(touch);'",
        "x\"\u{301} & (do shell script \"\(touch)\") & \"\u{301}",
        "'\u{FE0F}; \(touch); '\u{FE0F}", "'\u{20E3}", "'\u{200D}", "\\\u{301}", "\"\u{FE0F}",
        "¬\n\(touch)", "«data utxt0041»", "Café", "Cafe\u{301}", "🧹", "%s%n", "\u{2028}\u{2029}\u{85}",
        // Canonical decomposition (which `Process` applies to arguments) turns these into `;` and a backtick.
        "x\u{037E} \(touch)\u{037E}", "\u{1FEF}\(touch)\u{1FEF}",
    ]
}

/// SplitMix64, so fuzzing is repeatable.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("System · administrator script")
struct SystemAdministratorScriptTests {
    static let chains: [AdministratorScript.Chain] = [.sequence, .allOrNothing]

    @Test func hostileWordsRoundTripAsData() throws {
        for word in hostileWords(canary: "/tmp/never") {
            let first = SystemCommand("/usr/bin/printf", ["%s\\0", word])
            let second = SystemCommand("/opt/odd dir/tool's", [word, "-x"])
            for chain in Self.chains {
                let built = try #require(AdministratorScript.command([first, second], chain: chain))
                let decoded = AdminScriptDecoder.decode(built)
                #expect(decoded?.commands == [["/usr/bin/printf", "%s\\0", word], ["/opt/odd dir/tool's", word, "-x"]],
                        "\(word.debugDescription)")
                #expect(decoded?.separators == [chain.rawValue])
            }
        }
    }

    @Test func fuzzedWordsRoundTripAsData() throws {
        let alphabet = Array("\"'\\;$()`&|<>*?~#!{}[]=%@:,+-_./ \n\r\tabé“”«»¬🧹".unicodeScalars)
            + ["\u{301}", "\u{FE0F}", "\u{200D}", "\u{20E3}", "\u{2028}", "\u{85}"]
        var random = SeededGenerator(state: 0x5EED_0007)
        func word() -> String {
            var scalars = String.UnicodeScalarView()
            for _ in 0..<Int.random(in: 0...10, using: &random) { scalars.append(alphabet.randomElement(using: &random)!) }
            return String(scalars)
        }
        for _ in 0..<600 {
            let commands = (0..<Int.random(in: 1...3, using: &random)).map { _ in
                SystemCommand("/opt/" + word(), (0..<Int.random(in: 0...4, using: &random)).map { _ in word() })
            }
            let chain = Self.chains.randomElement(using: &random)!
            let built = try #require(AdministratorScript.command(commands, chain: chain))
            let decoded = AdminScriptDecoder.decode(built)
            #expect(decoded?.commands == commands.map { [$0.executable] + $0.arguments }, "\(commands)")
            #expect(decoded?.separators == Array(repeating: chain.rawValue, count: commands.count - 1))
        }
    }

    /// The same words through the real interpreters, without the privilege clause: AppleScript evaluates the literal
    /// (`return "…"`), then `/bin/sh -c` runs the line it produced, which only prints its arguments. Nothing may run
    /// in between, and every word must arrive intact. "Intact" is canonical decomposition (NFD): Foundation's
    /// `Process` passes every argument through `fileSystemRepresentation`, for the app's runner as for this test.
    @Test func realInterpretersKeepEveryWordLiteral() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let canary = fx.resolve("/canary").path
        let words = hostileWords(canary: canary)
        let printf = SystemCommand("/usr/bin/printf", ["%s\\0"] + words)
        let built = try #require(AdministratorScript.command([printf], chain: .sequence))
        let literal = try #require(AdminScriptDecoder.literal(built))

        let evaluated = try Self.run("/usr/bin/osascript", ["-e", "return " + literal])
        #expect(evaluated.status == 0, "\(evaluated.error)")
        var text = String(decoding: evaluated.output, as: UTF8.self)
        #expect(text.hasSuffix("\n"))
        text.removeLast()
        #expect(Array(text.unicodeScalars) == Array(Self.nfd(printf.shellLine).unicodeScalars), "AppleScript changed the line")
        #expect(text.unicodeScalars.elementsEqual(Self.nfd(AdminScriptDecoder.appleScriptText(literal) ?? "").unicodeScalars))

        let ran = try Self.run("/bin/sh", ["-c", text])
        #expect(ran.status == 0, "\(ran.error)")
        let received = ran.output.split(separator: 0, omittingEmptySubsequences: false).dropLast()
            .map { String(decoding: $0, as: UTF8.self) }
        #expect(received.count == words.count)
        for (sent, got) in zip(words, received) {
            #expect(Array(Self.nfd(sent).unicodeScalars) == Array(got.unicodeScalars), "\(sent.debugDescription) → \(got.debugDescription)")
        }
        #expect(!FileManager.default.fileExists(atPath: canary), "a word escaped its quotes")
    }

    @Test func chainsKeepTheirMeaning() throws {
        let fail = SystemCommand("/usr/bin/false", [])
        let say = SystemCommand("/usr/bin/printf", ["after"])
        for (chain, expected) in [(AdministratorScript.Chain.sequence, "after"), (.allOrNothing, "")] {
            let built = try #require(AdministratorScript.command([fail, say], chain: chain))
            let line = try #require(AdminScriptDecoder.literal(built).flatMap(AdminScriptDecoder.appleScriptText))
            let ran = try Self.run("/bin/sh", ["-c", line])
            #expect(String(decoding: ran.output, as: UTF8.self) == expected, "\(chain)")
        }
    }

    @Test func nulAndRelativeExecutablesAreRefused() async throws {
        let refusedCommands = [
            SystemCommand("/usr/sbin/networksetup", ["-removepreferredwirelessnetwork", "en0", "Home\0; reboot"]),
            SystemCommand("/bin/launch\0ctl", ["enable"]),
            SystemCommand("launchctl", ["enable", "system/com.vendor.helper"]),
            SystemCommand("PATH=/tmp", ["launchctl"]),
            SystemCommand("", []),
        ]
        let fine = SystemCommand("/bin/launchctl", ["enable", "system/com.vendor.helper"])
        for refused in refusedCommands {
            for chain in Self.chains {
                #expect(AdministratorScript.command([fine, refused], chain: chain) == nil, "\(refused)")
            }
            #expect(AdministratorScript.wrap([refused]) == AdministratorScript.refusal)
            #expect(SystemStep.admin([fine, refused]).invocation == AdministratorScript.refusal)
        }
        let refusal = AdministratorScript.refusal
        #expect(refusal.executable == AdministratorScript.osascript)
        #expect(!refusal.arguments.joined().contains("do shell script") && !refusal.arguments.joined().contains("administrator"))
        #expect(!refusal.arguments.joined().unicodeScalars.contains("\0"))

        // Through the changer: the runner only ever sees the refusal, never a NUL (Process would raise on it).
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "execution error") }
        let outcome = await SystemChanger(runner: runner, simulate: false)
            .perform(.admin([refusedCommands[0]]), confirmed: UserConfirmation())
        #expect(!outcome.isSuccess)
        #expect(runner.calls == [[refusal.executable] + refusal.arguments])
    }

    /// The refusal is an AppleScript that only raises an error: no shell, no password prompt.
    @Test func refusalOnlyFails() throws {
        let ran = try Self.run(AdministratorScript.refusal.executable, AdministratorScript.refusal.arguments)
        #expect(ran.status != 0 && ran.output.isEmpty)
        #expect(ran.error.contains("didn't run this command"))
    }

    @Test func emptyListKeepsItsOldShape() {
        #expect(AdministratorScript.wrap([]).arguments == ["-e", #"do shell script "" with administrator privileges"#])
    }

    @Test func combiningMarksCannotSlipPastTheQuotes() {
        // Before M7 this produced `'x'́;echo INJECTED;'\'''`: the shell closed the quote and ran `echo`.
        #expect(SystemCommandQuoting.quote("x'\u{301};echo INJECTED;'").unicodeScalars.elementsEqual(
            "'x'\\''\u{301};echo INJECTED;'\\'''".unicodeScalars))
        #expect(AdministratorScript.appleScriptString("a\"\u{301}b\\\u{FE0F}").unicodeScalars.elementsEqual(
            "\"a\\\"\u{301}b\\\\\u{FE0F}\"".unicodeScalars))
    }

    @Test func forgetCommandIsTheBuilderBehindTheAllowlist() throws {
        let ids = ["com.example.notes.pkg", "com.Vendor-App_2.pkg"]
        let forget = try #require(PackageReceipts.forgetCommand(ids))
        let built = try #require(AdministratorScript.command(ids.map { SystemCommand(PackageReceipts.pkgutil, ["--forget", $0]) },
                                                             chain: .allOrNothing))
        #expect(forget.executable == built.executable && forget.arguments == built.arguments)
        #expect(AdminScriptDecoder.decode(built)?.separators == [" && "])
        // The builder would quote these safely, but the allowlist refuses them before it is asked.
        for odd in ["com.x; reboot", "com.x'\u{301}", "com.x y"] {
            #expect(AdministratorScript.command([SystemCommand(PackageReceipts.pkgutil, ["--forget", odd])], chain: .allOrNothing) != nil)
            #expect(PackageReceipts.forgetCommand([odd]) == nil)
        }
    }

    static func nfd(_ text: String) -> String { text.decomposedStringWithCanonicalMapping }

    /// Test-only process helper; the commands it runs here only print or raise an error.
    static func run(_ executable: String, _ arguments: [String]) throws -> (status: Int32, output: Data, error: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let output = out.fileHandleForReading.readDataToEndOfFile()
        let error = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, output, String(decoding: error, as: UTF8.self))
    }
}
