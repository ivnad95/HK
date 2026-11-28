import Foundation

public struct InstalledApp: Sendable, Hashable {
    public let name: String
    public let bundleID: String
    public let url: URL
    /// App groups from the signature (deep scans only).
    public let groups: [String]
    /// Bundle IDs of the helpers, XPC services, login items and extensions inside the bundle (deep scans only).
    public let componentIdentifiers: [String]

    public init(name: String, bundleID: String, url: URL, groups: [String] = [], componentIdentifiers: [String] = []) {
        self.name = name
        self.bundleID = bundleID
        self.url = url
        self.groups = groups
        self.componentIdentifiers = componentIdentifiers
    }
}

/// Installed apps by bundle ID, used to name the owner of a cache/log/support folder.
public struct AppIndex: Sendable {
    public static let macOSOwner = "macOS"
    public let apps: [InstalledApp]
    private let byID: [String: InstalledApp]         // lowercased bundle ID, then helper IDs
    private let byName: [String: InstalledApp]       // lowercased display name
    private let claimants: [String: [InstalledApp]] // lowercased group or helper ID → every app declaring it

    public init(apps: [InstalledApp]) {
        var byID: [String: InstalledApp] = [:]
        var byName: [String: InstalledApp] = [:]
        var claimants: [String: [InstalledApp]] = [:]
        for app in apps {
            byID[app.bundleID.lowercased()] = byID[app.bundleID.lowercased()] ?? app
            byName[app.name.lowercased()] = byName[app.name.lowercased()] ?? app
            for claimed in app.groups + app.componentIdentifiers { claimants[claimed.lowercased(), default: []].append(app) }
        }
        self.apps = Array(byID.values)
        // Helper IDs after every app's own ID, so an app always owns its own name first.
        for app in apps {
            for identifier in app.componentIdentifiers { byID[identifier.lowercased()] = byID[identifier.lowercased()] ?? app }
        }
        self.byID = byID
        self.byName = byName
        self.claimants = claimants
    }

    /// Another installed app that declares `identifier` (a group in its signature, a helper inside its bundle);
    /// nil when the app with `bundleID` is the only one. Shared data is never preselected.
    public func otherClaimant(of identifier: String, excluding bundleID: String?) -> InstalledApp? {
        claimants[identifier.lowercased()]?.first { $0.bundleID.caseInsensitiveCompare(bundleID ?? "") != .orderedSame }
    }

    /// Reads `CFBundleIdentifier` from apps in the standard folders (one level of sub-folders). A deep scan also
    /// reads each app's signature (its groups) and the bundles inside it (helper IDs): slower, for the uninstaller
    /// and the leftovers scan. Apps are ordered by path, so ties between them resolve the same way every time.
    public static func scan(_ roots: Roots, deep: Bool = false) -> AppIndex {
        let folders = [roots.path("/Applications"), roots.home("Applications"),
                       roots.path("/System/Applications"), roots.path("/Applications/Utilities"),
                       roots.path("/System/Applications/Utilities")]
        var apps: [InstalledApp] = []
        for folder in folders {
            guard case .success(let entries) = DirectoryListing.list(folder) else { continue }
            for entry in entries where entry.isDirectory {
                if entry.name.hasSuffix(".app") {
                    if let app = readApp(entry.url, deep: deep) { apps.append(app) }
                } else if !entry.name.hasPrefix(".") , entry.name != "Utilities",
                          case .success(let nested) = DirectoryListing.list(entry.url) {
                    for inner in nested where inner.isDirectory && inner.name.hasSuffix(".app") {
                        if let app = readApp(inner.url, deep: deep) { apps.append(app) }
                    }
                }
            }
        }
        return AppIndex(apps: apps.sorted { $0.url.path < $1.url.path })
    }

    static func readApp(_ url: URL, deep: Bool = false) -> InstalledApp? {
        // Bounded and link-free, like the nested bundles' plists (M24b review).
        guard let plist = BoundedPlist.read(url.appendingPathComponent("Contents/Info.plist").path),
              let bundleID = plist["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }
        let name = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        guard deep else { return InstalledApp(name: name, bundleID: bundleID, url: url) }
        let components = BundleComponents.read(url, bundleID: bundleID, plist: plist)
        return InstalledApp(name: name, bundleID: bundleID, url: url, groups: CodeSigning.read(url).applicationGroups,
                            componentIdentifiers: components.identifiers + components.helperLabels
                                + components.frameworkIdentifiers) // frameworks: claimants only (M24b review)
    }

    public func app(bundleID: String) -> InstalledApp? { byID[bundleID.lowercased()] }

    /// Owner for a folder named after a bundle ID (`com.vendor.App`, `com.vendor.App.helper`)
    /// or an app name. Apple-namespaced folders without an installed app belong to macOS.
    public func owner(forFolderName folder: String) -> (bundleID: String, name: String)? {
        var candidate = folder.hasSuffix(".plist") ? String(folder.dropLast(6)) : folder
        if candidate.hasSuffix(".savedState") { candidate = String(candidate.dropLast(11)) }
        let lowered = candidate.lowercased()
        // Exact match, then progressively shorter reverse-DNS prefixes; `-` is a child separator like `.`
        // (`com.1password.1password-launcher` belongs to `com.1password.1password`).
        var parts = lowered.split(separator: ".")
        while parts.count >= 2 {
            if let app = byID[parts.joined(separator: ".")] { return (app.bundleID, app.name) }
            if let last = parts.last, let dash = last.firstIndex(of: "-"),
               let app = byID[(parts.dropLast() + [last[..<dash]]).joined(separator: ".")] {
                return (app.bundleID, app.name)
            }
            parts.removeLast()
        }
        if let app = byName[lowered] { return (app.bundleID, app.name) }
        if lowered.hasPrefix("com.apple.") || lowered == "com.apple" {
            return (candidate, Self.macOSOwner)
        }
        return nil
    }
}
