import Foundation

public enum BrowserID: String, Sendable, CaseIterable, Codable, Hashable {
    case safari, chrome, firefox
}

public struct BrowserInfo: Sendable {
    public let id: BrowserID
    public let name: String
    /// Any of these running means the browser is open (Firefox editions share one profile folder).
    public let bundleIDs: [String]
    /// The bundle ID used to quit it on the user's click.
    public var primaryBundleID: String { bundleIDs[0] }
    /// App locations (`~` = home).
    public let appPaths: [String]
    /// Data folder, relative to home.
    public let dataFolder: String
}

/// The kinds of trace a browser leaves. A single file often holds several kinds.
public enum TraceKind: String, Sendable, CaseIterable, Codable, Hashable {
    case history, cookies, localStorage, autofill, downloads, searchQueries, sessionTabs, passwords

    public var title: String {
        switch self {
        case .history: "History"
        case .cookies: "Cookies"
        case .localStorage: "Website data"
        case .autofill: "Autofill"
        case .downloads: "Downloads list"
        case .searchQueries: "Search queries"
        case .sessionTabs: "Last-session tabs"
        case .passwords: "Saved passwords"
        }
    }

    public var symbol: String {
        switch self {
        case .history: "clock.arrow.circlepath"
        case .cookies: "circle.hexagongrid"
        case .localStorage: "internaldrive"
        case .autofill: "character.cursor.ibeam"
        case .downloads: "arrow.down.circle"
        case .searchQueries: "magnifyingglass"
        case .sessionTabs: "square.on.square"
        case .passwords: "key"
        }
    }
}

public enum BrowserCatalog {
    public static let safari = BrowserInfo(id: .safari, name: "Safari", bundleIDs: ["com.apple.Safari"],
                                           appPaths: ["/Applications/Safari.app"], dataFolder: "Library/Safari")
    public static let chrome = BrowserInfo(id: .chrome, name: "Google Chrome", bundleIDs: ["com.google.Chrome"],
                                           appPaths: ["/Applications/Google Chrome.app", "~/Applications/Google Chrome.app"],
                                           dataFolder: "Library/Application Support/Google/Chrome")
    public static let firefox = BrowserInfo(
        id: .firefox, name: "Firefox",
        bundleIDs: ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly"],
        appPaths: ["/Applications/Firefox.app", "/Applications/Firefox Developer Edition.app",
                   "/Applications/Firefox Nightly.app", "~/Applications/Firefox.app"],
        dataFolder: "Library/Application Support/Firefox")

    public static let all = [safari, chrome, firefox]

    public static func info(_ id: BrowserID) -> BrowserInfo {
        switch id {
        case .safari: safari
        case .chrome: chrome
        case .firefox: firefox
        }
    }

    /// Browsers that are open, from the bundle IDs of running apps (the app passes
    /// `NSWorkspace.runningApplications`; Core stays UI-free).
    public static func running(in bundleIDs: Set<String>) -> Set<BrowserID> {
        Set(all.filter { browser in browser.bundleIDs.contains { bundleIDs.contains($0) } }.map(\.id))
    }

    /// Installed = the app exists, or its data folder does (traces outlive an uninstalled browser).
    public static func isPresent(_ browser: BrowserInfo, roots: Roots) -> Bool {
        let apps = browser.appPaths.map { $0.hasPrefix("~/") ? roots.home(String($0.dropFirst(2))) : roots.path($0) }
        return (apps + [roots.home(browser.dataFolder)]).contains { PathUtils.lstatError($0.path) == 0 }
    }
}

public struct BrowserProfile: Sendable, Hashable {
    public let name: String
    public let folder: URL
}

/// Profile discovery: Chrome's `Local State` + `Default`/`Profile N` folders, Firefox's `profiles.ini`.
public enum BrowserProfiles {
    public static func chrome(_ root: URL) -> [BrowserProfile] {
        var names: [String: String] = [:]
        if let data = try? Data(contentsOf: root.appendingPathComponent("Local State")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let cache = (json["profile"] as? [String: Any])?["info_cache"] as? [String: Any] {
            for (folder, value) in cache {
                names[folder] = (value as? [String: Any])?["name"] as? String ?? folder
            }
        }
        var folders = Set(names.keys)
        if case .success(let entries) = DirectoryListing.list(root) {
            for entry in entries where entry.isDirectory && (entry.name == "Default" || entry.name.hasPrefix("Profile ")) {
                folders.insert(entry.name)
            }
        }
        return folders.compactMap { folder -> BrowserProfile? in
            guard !folder.contains("/"), folder != "..", folder != "." else { return nil }
            let url = root.appendingPathComponent(folder, isDirectory: true)
            guard PathUtils.isDirectory(url.path) else { return nil }
            return BrowserProfile(name: names[folder] ?? folder, folder: url)
        }
        .sorted { order($0.folder.lastPathComponent) < order($1.folder.lastPathComponent) }
    }

    private static func order(_ folder: String) -> Int {
        folder == "Default" ? 0 : Int(folder.dropFirst("Profile ".count)) ?? 9_999
    }

    /// `profiles.ini` → profile folders. Relative paths must stay inside the Firefox folder;
    /// absolute ones inside home. Falls back to `Profiles/*` when there's no ini.
    public static func firefox(_ root: URL, roots: Roots) -> [BrowserProfile] {
        guard let text = try? String(contentsOf: root.appendingPathComponent("profiles.ini"), encoding: .utf8) else {
            guard case .success(let entries) = DirectoryListing.list(root.appendingPathComponent("Profiles")) else { return [] }
            return entries.filter(\.isDirectory).map { BrowserProfile(name: $0.name, folder: $0.url) }
                .sorted { $0.name < $1.name }
        }
        var profiles: [BrowserProfile] = []
        for (section, values) in parseINI(text) where section.hasPrefix("Profile") {
            guard let path = values["Path"], !path.isEmpty else { continue }
            let folder: URL
            if values["IsRelative"] == "1" {
                folder = URL(fileURLWithPath: PathUtils.normalize(root.path + "/" + path), isDirectory: true)
                guard PathUtils.isStrictlyInside(folder.path, root.path) else { continue }
            } else {
                folder = URL(fileURLWithPath: PathUtils.normalize(roots.mapped(path).path), isDirectory: true)
                guard PathUtils.isStrictlyInside(folder.path, roots.home.path) else { continue }
            }
            guard PathUtils.isDirectory(folder.path) else { continue }
            profiles.append(BrowserProfile(name: values["Name"] ?? folder.lastPathComponent, folder: folder))
        }
        return profiles
    }

    /// Minimal INI parser: `[Section]` headers and `key=value` lines, in file order.
    public static func parseINI(_ text: String) -> [(String, [String: String])] {
        var sections: [(String, [String: String])] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                sections.append((String(line.dropFirst().dropLast()), [:]))
            } else if let equals = line.firstIndex(of: "="), !sections.isEmpty {
                let key = line[..<equals].trimmingCharacters(in: .whitespaces)
                sections[sections.count - 1].1[key] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return sections
    }
}
