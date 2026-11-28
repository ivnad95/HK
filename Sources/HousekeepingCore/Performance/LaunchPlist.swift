import Foundation

/// Where a launchd plist lives decides its domain and what Housekeeper may do with it.
public enum LaunchItemKind: String, Sendable, CaseIterable, Codable {
    case userAgent, globalAgent, daemon

    /// Folder, as an absolute path (`~` = home).
    public var folder: String {
        switch self {
        case .userAgent: "~/Library/LaunchAgents"
        case .globalAgent: "/Library/LaunchAgents"
        case .daemon: "/Library/LaunchDaemons"
        }
    }

    public var title: String {
        switch self {
        case .userAgent: "Your agent"
        case .globalAgent: "Agent for all users"
        case .daemon: "System daemon"
        }
    }

    func url(in roots: Roots) -> URL {
        folder.hasPrefix("~/") ? roots.home(String(folder.dropFirst(2))) : roots.path(folder)
    }
}

/// What a launch item actually runs.
public enum LaunchTarget: Sendable, Hashable {
    /// A program, as an absolute path written in the plist.
    case binary(String)
    /// An interpreter running a script file; the script is what gets checked.
    case script(interpreter: String, script: String)
    /// An interpreter running an inline command (`sh -c "…"`).
    case inline(interpreter: String)
    /// `BundleProgram`: a path relative to an app bundle that registered the item.
    case insideApp(String)
    case none

    /// The file whose existence and signature describe the item.
    public var checkedPath: String? {
        switch self {
        case .binary(let path): path
        case .script(_, let script): script
        case .inline, .insideApp, .none: nil
        }
    }
}

/// The parts of a launchd plist Housekeeper reads.
public struct LaunchPlist: Sendable, Equatable {
    public var label: String?
    public var program: String?
    public var arguments: [String] = []
    public var bundleProgram: String?
    public var runAtLoad = false
    public var keepAlive = false
    /// The plist's own `Disabled` key (launchctl overrides are read separately).
    public var disabledKey = false
    public var associatedBundleIDs: [String] = []

    public static func parse(_ data: Data) -> LaunchPlist? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        var result = LaunchPlist()
        result.label = plist["Label"] as? String
        result.arguments = (plist["ProgramArguments"] as? [Any])?.compactMap { $0 as? String } ?? []
        result.program = (plist["Program"] as? String) ?? result.arguments.first
        result.bundleProgram = plist["BundleProgram"] as? String
        result.runAtLoad = plist["RunAtLoad"] as? Bool ?? false
        // KeepAlive is a Bool or a dictionary of conditions; either way the job is restarted.
        if let keepAlive = plist["KeepAlive"] as? Bool { result.keepAlive = keepAlive } else { result.keepAlive = plist["KeepAlive"] is [String: Any] }
        result.disabledKey = plist["Disabled"] as? Bool ?? false
        result.associatedBundleIDs = (plist["AssociatedBundleIdentifiers"] as? [String])
            ?? (plist["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
        return result
    }

    public var target: LaunchTarget { LaunchItemRules.target(program: program, arguments: arguments, bundleProgram: bundleProgram) }
}

/// Pure rules: target resolution and the never-list-Apple's-items exclusion.
public enum LaunchItemRules {
    /// Program locations that belong to macOS (sealed system volume and Apple's own folders).
    static let systemPrefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"]
    static let userPrefixes = ["/usr/local/"]
    static let interpreters: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "env", "python", "python3",
                                            "perl", "ruby", "osascript", "node", "php", "swift"]

    public static func isSystemPath(_ path: String) -> Bool {
        if userPrefixes.contains(where: { path.hasPrefix($0) }) { return false }
        return systemPrefixes.contains { path.hasPrefix($0) }
    }

    static func isInterpreter(_ program: String) -> Bool {
        var name = (program as NSString).lastPathComponent
        // python3.12 → python3, ruby3.3 → ruby
        while let last = name.last, last.isNumber || last == "." { name.removeLast() }
        return interpreters.contains(name) || interpreters.contains((program as NSString).lastPathComponent)
    }

    public static func target(program: String?, arguments: [String], bundleProgram: String?) -> LaunchTarget {
        guard let program, !program.isEmpty else {
            return bundleProgram.map(LaunchTarget.insideApp) ?? .none
        }
        guard program.hasPrefix("/") else {
            // launchd resolves a bare name through PATH; it can't be pinned to one file.
            return .inline(interpreter: program)
        }
        guard isInterpreter(program) else { return .binary(program) }
        let script = arguments.dropFirst().first { $0.hasPrefix("/") && !$0.hasPrefix("-") }
        return script.map { .script(interpreter: program, script: $0) } ?? .inline(interpreter: program)
    }

    /// True for items that belong to macOS. They are never listed and never touched.
    public static func isAppleItem(target: LaunchTarget, signing: SigningVerdict) -> Bool {
        if signing == .apple { return true }
        if let path = target.checkedPath, isSystemPath(path) { return true }
        return false
    }

    /// A label in Apple's namespace on something Apple didn't sign deserves a closer look.
    public static func usesAppleStyleName(_ label: String) -> Bool {
        label.lowercased().hasPrefix("com.apple.")
    }
}

/// Parsers for read-only `launchctl` output.
public enum LaunchctlOutput {
    /// `launchctl print-disabled <domain>`: `"label" => disabled|enabled` (older: `=> true|false`).
    public static func disabled(_ text: String) -> [String: Bool] {
        var result: [String: Bool] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.components(separatedBy: "=>")
            guard parts.count == 2 else { continue }
            let label = parts[0].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            guard !label.isEmpty else { continue }
            result[label] = value == "disabled" || value == "true"
        }
        return result
    }

    /// The `services = { … }` block of `launchctl print <domain>`: label → pid (0 = loaded, not running).
    public static func services(_ text: String) -> [String: Int] {
        var result: [String: Int] = [:]
        var inside = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inside {
                if trimmed == "services = {" { inside = true }
                continue
            }
            if trimmed == "}" { break }
            let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard tokens.count >= 3, let pid = Int(tokens[0]) else { continue }
            result[tokens[2...].joined(separator: " ")] = pid
        }
        return result
    }
}
