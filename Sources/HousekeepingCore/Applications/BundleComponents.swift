import Foundation

/// Identifiers an app declares inside its own bundle: the bundle IDs of helpers, XPC services, plug-ins, frameworks,
/// login items and extensions one level below the usual folders, and the labels of its privileged helpers
/// (`SMPrivilegedExecutables`). Helpers name their own containers, caches, script folders and launchd jobs, so an
/// uninstall that only knows the app's ID misses them. M24b; idea from WonderBox (MIT), uninstally (MIT) and
/// AppWipe (MIT).
///
/// Bounded and untrusting: one listing per folder, at most `bundleLimit` bundles per app, each Info.plist read through
/// `BoundedPlist` (a regular file under 1 MiB, final symlink not followed), symlinked bundles skipped, and every
/// identifier must look like a reverse-DNS name. Nothing is loaded with `Bundle(url:)`. Apple's namespace is refused
/// unless the app itself lives there, so a crafted plist can't claim `com.apple.*` data.
struct BundleComponents: Sendable {
    static let folders = ["Contents/Helpers", "Contents/XPCServices", "Contents/PlugIns",
                          "Contents/Library/LoginItems", "Contents/Library/SystemExtensions", "Contents/Library/QuickLook",
                          "Contents/Library/Spotlight", "Contents/Library/Services"]
    /// Frameworks are shared code identities (Sparkle, Electron, Python): they make the app a claimant, so their
    /// files read as shared, but never an owner (M24b review).
    static let frameworksFolder = "Contents/Frameworks"
    static let bundleLimit = 128

    let identifiers: [String]
    let helperLabels: [String]
    let frameworkIdentifiers: [String]

    /// `plist` is the app's own Info.plist, already read by the caller.
    static func read(_ bundleURL: URL, bundleID: String?, plist: [String: Any]) -> BundleComponents {
        let labels = (plist["SMPrivilegedExecutables"] as? [String: Any]).map { Array($0.keys) } ?? []
        var budget = bundleLimit
        let found = folders.flatMap { identifiers(in: bundleURL.appendingPathComponent($0), budget: &budget) }
        let frameworks = identifiers(in: bundleURL.appendingPathComponent(frameworksFolder), budget: &budget)
        return BundleComponents(identifiers: accepted(found, app: bundleID), helperLabels: accepted(labels, app: bundleID),
                                frameworkIdentifiers: accepted(frameworks, app: bundleID))
    }

    static func identifiers(in folder: URL, budget: inout Int) -> [String] {
        guard budget > 0, case .success(let entries) = DirectoryListing.list(folder) else { return [] }
        var found: [String] = []
        for entry in entries where entry.isDirectory && !entry.isSymlink && budget > 0 {
            budget -= 1
            if let identifier = identifier(of: entry) { found.append(identifier) }
        }
        return found
    }

    /// A nested bundle's `CFBundleIdentifier` (frameworks keep their Info.plist under `Resources`).
    static func identifier(of entry: ListedEntry) -> String? {
        let relative = entry.name.lowercased().hasSuffix(".framework") ? "Resources/Info.plist" : "Contents/Info.plist"
        return BoundedPlist.read(entry.url.appendingPathComponent(relative).path)?["CFBundleIdentifier"] as? String
    }

    /// Reverse-DNS names only, never the app's own ID, Apple's namespace only for Apple's own apps; sorted, unique.
    static func accepted(_ identifiers: [String], app bundleID: String?) -> [String] {
        let appleApp = bundleID.map(ComponentMatcher.isAppleNamespace) ?? false
        let kept = identifiers.filter { identifier in
            ComponentMatcher.looksLikeBundleID(identifier) && (appleApp || !ComponentMatcher.isAppleNamespace(identifier))
                && identifier.caseInsensitiveCompare(bundleID ?? "") != .orderedSame
        }
        var seen = Set<String>()
        return kept.sorted().filter { seen.insert($0.lowercased()).inserted }
    }
}
