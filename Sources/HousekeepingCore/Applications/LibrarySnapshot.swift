import Foundation

/// A Library folder that can hold per-app data, and how entries in it are matched.
struct LibraryLocation: Sendable {
    enum Rule: Sendable {
        /// Entries named after a bundle ID (optionally with `.plist` etc.).
        case bundleID
        /// Bundle ID or one of the app's names (Application Support, Caches, Logs).
        case bundleIDOrName
        /// ByHost preferences: `<bundleID>.<per-Mac ID>.plist`.
        case byHost
        /// Bundle ID, or `group.<id>` / `<TeamID>.<id>` (group containers, shared script folders).
        case groupPrefixed
        /// Crash reports named after the executable.
        case diagnostics
        /// launchd plists, also matched by their contents.
        case launchJobs
    }

    let kind: ComponentKind
    let path: String
    let rule: Rule
    /// Root-owned folders are listed only (no privileged helper in v1).
    let isSystem: Bool
    /// The leftovers category this folder feeds, if any.
    let leftoverCategory: String?

    func url(_ roots: Roots) -> URL { isSystem ? roots.path(path) : roots.home(path) }

    static let all: [LibraryLocation] = [
        .init(kind: .supportingFiles, path: "Library/Application Support", rule: .bundleIDOrName, isSystem: false, leftoverCategory: "leftoverSupport"),
        .init(kind: .supportingFiles, path: "Library/Application Scripts", rule: .groupPrefixed, isSystem: false, leftoverCategory: "leftoverSupport"),
        .init(kind: .supportingFiles, path: "Library/HTTPStorages", rule: .bundleID, isSystem: false, leftoverCategory: "leftoverWebData"),
        .init(kind: .supportingFiles, path: "Library/WebKit", rule: .bundleID, isSystem: false, leftoverCategory: "leftoverWebData"),
        .init(kind: .supportingFiles, path: "Library/Cookies", rule: .bundleID, isSystem: false, leftoverCategory: "leftoverWebData"),
        .init(kind: .caches, path: "Library/Caches", rule: .bundleIDOrName, isSystem: false, leftoverCategory: "leftoverCaches"),
        .init(kind: .logs, path: "Library/Logs", rule: .bundleIDOrName, isSystem: false, leftoverCategory: "leftoverLogs"),
        .init(kind: .logs, path: "Library/Logs/DiagnosticReports", rule: .diagnostics, isSystem: false, leftoverCategory: nil),
        .init(kind: .preferences, path: "Library/Preferences", rule: .bundleID, isSystem: false, leftoverCategory: "leftoverPreferences"),
        .init(kind: .preferences, path: "Library/Preferences/ByHost", rule: .byHost, isSystem: false, leftoverCategory: "leftoverPreferences"),
        .init(kind: .containers, path: "Library/Containers", rule: .bundleID, isSystem: false, leftoverCategory: "leftoverContainers"),
        .init(kind: .containers, path: "Library/Group Containers", rule: .groupPrefixed, isSystem: false, leftoverCategory: nil),
        .init(kind: .savedState, path: "Library/Saved Application State", rule: .bundleID, isSystem: false, leftoverCategory: "leftoverSavedState"),
        .init(kind: .launchAgents, path: "Library/LaunchAgents", rule: .launchJobs, isSystem: false, leftoverCategory: nil),
        .init(kind: .supportingFiles, path: "/Library/Application Support", rule: .bundleIDOrName, isSystem: true, leftoverCategory: nil),
        .init(kind: .preferences, path: "/Library/Preferences", rule: .bundleID, isSystem: true, leftoverCategory: nil),
        .init(kind: .launchAgents, path: "/Library/LaunchAgents", rule: .launchJobs, isSystem: true, leftoverCategory: nil),
        .init(kind: .launchAgents, path: "/Library/LaunchDaemons", rule: .launchJobs, isSystem: true, leftoverCategory: nil),
        .init(kind: .binaries, path: "/Library/PrivilegedHelperTools", rule: .bundleID, isSystem: true, leftoverCategory: nil),
    ]
}

/// A launchd job definition found in a LaunchAgents/LaunchDaemons folder.
struct LaunchJob: Sendable {
    let label: String?
    let program: String?
    let associatedBundleIDs: [String]

    static func read(_ url: URL) -> LaunchJob? {
        guard let plist = BoundedPlist.read(url.path) else { return nil } // bounded, link-free (M24b review)
        return LaunchJob(label: plist["Label"] as? String,
                         program: (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first,
                         associatedBundleIDs: plist["AssociatedBundleIdentifiers"] as? [String]
                            ?? (plist["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? [])
    }
}

/// An app kept in the Dock (read from the Dock's preferences, never written).
struct DockTile: Sendable {
    let bundleID: String?
    let path: String?

    static func read(_ roots: Roots) -> [DockTile] {
        let url = roots.home("Library/Preferences/com.apple.dock.plist")
        guard let plist = BoundedPlist.read(url.path), let apps = plist["persistent-apps"] as? [[String: Any]] else { return [] }
        return apps.compactMap { tile in
            guard let data = tile["tile-data"] as? [String: Any] else { return nil }
            let file = (data["file-data"] as? [String: Any])?["_CFURLString"] as? String
            let path = file.flatMap { URL(string: $0)?.path }.map { PathUtils.normalize($0) }
            return DockTile(bundleID: data["bundle-identifier"] as? String, path: path)
        }
    }
}

/// One read-only pass over every Library folder in `LibraryLocation.all`, shared by all
/// component lookups of a session (each lookup then only filters and measures).
struct LibrarySnapshot: Sendable {
    struct Folder: Sendable {
        let location: LibraryLocation
        let url: URL
        let entries: [ListedEntry]
        let denied: Bool
        /// Parsed launchd plists, by entry path (`.launchJobs` folders only).
        let jobs: [String: LaunchJob]
        /// Bundle IDs of UUID-named containers, by entry name, from macOS's own metadata (`Library/Containers`
        /// only, and only with Full Disk Access).
        let containerIDs: [String: String]

        /// The identifier an entry is named after, or (a UUID-named container) attributed to.
        func identifier(for entry: ListedEntry) -> String {
            containerIDs[entry.name] ?? ComponentMatcher.identifier(fromEntryName: entry.name, byHost: location.rule == .byHost)
        }
    }

    let folders: [Folder]
    let dock: [DockTile]

    /// `fullDiskAccess` nil: probe for it. Container metadata is read only when it's granted, because reading
    /// inside other apps' containers prompts otherwise (the same gate as the Cleanup module's container caches).
    static func read(_ roots: Roots, fullDiskAccess: Bool? = nil) -> LibrarySnapshot {
        let granted = fullDiskAccess ?? (FullDiskAccess.check(roots).status == .granted)
        let folders = LibraryLocation.all.map { location -> Folder in
            let url = location.url(roots)
            switch DirectoryListing.list(url) {
            case .success(let entries):
                let visible = entries.filter { !$0.isDataless && !$0.name.hasPrefix(".") }
                var jobs: [String: LaunchJob] = [:]
                if location.rule == .launchJobs {
                    for entry in visible where entry.name.hasSuffix(".plist") && !entry.isDirectory {
                        if let job = LaunchJob.read(entry.url) { jobs[entry.url.path] = job }
                    }
                }
                let isContainers = location.kind == .containers && location.rule == .bundleID
                return Folder(location: location, url: url, entries: visible, denied: false, jobs: jobs,
                              containerIDs: granted && isContainers ? containerIDs(visible) : [:])
            case .failure(let error):
                let denied = error.code == .EACCES || error.code == .EPERM
                return Folder(location: location, url: url, entries: [], denied: denied, jobs: [:], containerIDs: [:])
            }
        }
        return LibrarySnapshot(folders: folders, dock: DockTile.read(roots))
    }

    /// UUID-named containers → the bundle ID macOS recorded for them; those without a record are left out.
    /// M24b; idea from WonderBox (MIT) and AppWipe (MIT).
    static func containerIDs(_ entries: [ListedEntry]) -> [String: String] {
        let named = entries.filter { $0.isDirectory && !$0.isSymlink && UUID(uuidString: $0.name) != nil }
        let pairs = named.map { ($0.name, ContainerMetadata.identifier(of: $0)) }.filter { $0.0 != $0.1 }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }
}
