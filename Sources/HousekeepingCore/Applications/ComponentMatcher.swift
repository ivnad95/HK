import Foundation

/// Pure naming rules shared by component discovery and the leftovers scan.
///
/// Bundle-ID matches are exact or dotted children (`com.vendor.app`, `com.vendor.app.helper`),
/// never siblings (`com.vendor.appplus`). Name matches are whole names (`Notes`, not `NotesPlus`).
public enum ComponentMatcher {
    /// The identifier a Library entry is named after: drops `.plist`, `.savedState` and
    /// `.binarycookies`, and in ByHost the per-Mac suffix (`.<UUID>` or `.<12 hex digits>`).
    public static func identifier(fromEntryName name: String, byHost: Bool = false) -> String {
        var identifier = name
        for suffix in [".plist", ".savedState", ".binarycookies"]
        where identifier.lowercased().hasSuffix(suffix.lowercased()) {
            identifier = String(identifier.dropLast(suffix.count))
            break
        }
        if byHost, let dot = identifier.lastIndex(of: "."), isHostSuffix(identifier[identifier.index(after: dot)...]) {
            identifier = String(identifier[..<dot])
        }
        return identifier
    }

    static func isHostSuffix(_ suffix: Substring) -> Bool {
        if suffix.count == 36 { return UUID(uuidString: String(suffix)) != nil }
        return suffix.count == 12 && suffix.allSatisfy(\.isHexDigit)
    }

    /// `identifier` is `bundleID` itself or a child of it after `.` or `-` (`com.vendor.app.helper`,
    /// `com.1password.1password-launcher`). Case-insensitive. The `-` separator: idea from AppWipe (MIT).
    public static func belongs(_ identifier: String, to bundleID: String) -> Bool {
        let id = identifier.lowercased()
        let owner = bundleID.lowercased()
        return id == owner || id.hasPrefix(owner + ".") || id.hasPrefix(owner + "-")
    }

    /// `ABCDE12345.com.vendor.app` → `com.vendor.app`: a few apps carry their Team ID in front of their own bundle
    /// ID while their Library items don't. Nil when there is no such prefix. Idea from diskwise (Apache-2.0).
    public static func strippingTeamIDPrefix(_ identifier: String) -> String? {
        let parts = identifier.split(separator: ".", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 10,
              parts[0].allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { return nil }
        return String(parts[1])
    }

    /// Whole-name match against one of the app's names (case-insensitive, at least 3 characters). Shared Library
    /// folders are never claimed by name.
    public static func nameMatches(_ entryName: String, names: [String]) -> Bool {
        guard !sharedFolderNames.contains(entryName.lowercased()) else { return false }
        return names.contains { $0.count >= 3 && $0.caseInsensitiveCompare(entryName) == .orderedSame }
    }

    /// Folders many apps or macOS itself keep under `~/Library` and its name-matched sub-folders, so an app called
    /// "Fonts" or "CrashReporter" never claims them. Lowercased. Idea from WonderBox (MIT).
    public static let sharedFolderNames: Set<String> = [
        "application support", "application scripts", "caches", "containers", "group containers", "cookies", "fonts",
        "keychains", "launchagents", "logs", "preferences", "saved application state", "httpstorages", "webkit",
        "metadata", "mail", "messages", "safari", "mobile documents", "cloudstorage", "developer", "autosave information",
        "accounts", "calendars", "contacts", "reminders", "photos", "sounds", "colors", "scripts", "services", "spelling",
        "dictionaries", "printers", "screen savers", "widgets", "input methods", "keyboard layouts", "internet plug-ins",
        "preferencepanes", "quicklook", "spotlight", "audio", "crashreporter", "diagnosticreports", "addressbook", "icloud",
        "mobilesync", "syncservices", "dock", "clouddocs", "fileprovider", "knowledge", "sharedfilelist", "temporaryitems",
        "cloudkit",
    ]

    /// Crash, hang and diagnostic reports are named `<process>-<date>…` or `<process>_<date>…`.
    public static func isDiagnosticReport(_ fileName: String, executable: String) -> Bool {
        guard executable.count >= 2 else { return false }
        let lower = fileName.lowercased()
        guard [".ips", ".crash", ".hang", ".diag", ".spin"].contains(where: { lower.hasSuffix($0) }) else { return false }
        return fileName.hasPrefix(executable + "-") || fileName.hasPrefix(executable + "_")
    }

    /// `group.<id>` or `<TeamID>.<id>` (group containers, shared script folders) → `<id>`.
    public static func strippingGroupPrefix(_ name: String, teamID: String?) -> String? {
        if name.lowercased().hasPrefix("group.") { return String(name.dropFirst(6)) }
        if let teamID, !teamID.isEmpty, name.hasPrefix(teamID + ".") { return String(name.dropFirst(teamID.count + 1)) }
        return nil
    }

    /// Reverse-DNS names such as `com.vendor.app`: three or more parts, a short lowercase first part.
    public static func looksLikeBundleID(_ identifier: String) -> Bool {
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, let first = parts.first, (2...6).contains(first.count),
              first.allSatisfy({ $0.isASCII && $0.isLowercase }) else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }

    /// Apple's own namespace. Never offered as a leftover.
    public static func isAppleNamespace(_ identifier: String) -> Bool {
        let id = identifier.lowercased()
        return id == "com.apple" || id.hasPrefix("com.apple.") || id.contains(".com.apple.")
    }
}
