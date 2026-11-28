import CoreServices
import Foundation

/// Spotlight attributes of an app bundle, read with `MDItem` (read-only).
struct SpotlightAppAttributes: Sendable {
    var lastUsed: Date?
    var dateAdded: Date?
    /// Allocated size of the whole bundle, when Spotlight has indexed it.
    var physicalSize: Int64?

    static func read(_ url: URL) -> SpotlightAppAttributes {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return SpotlightAppAttributes() }
        let size = (MDItemCopyAttribute(item, "kMDItemPhysicalSize" as CFString) as? NSNumber)?.int64Value
        return SpotlightAppAttributes(
            lastUsed: MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date,
            dateAdded: MDItemCopyAttribute(item, kMDItemDateAdded) as? Date,
            physicalSize: size.flatMap { $0 > 0 ? $0 : nil })
    }
}

/// Launch Services lookups, used to tell whether a bundle ID still has an installed app
/// somewhere outside the standard folders (helper apps, other volumes).
public enum LaunchServicesLookup {
    /// App bundles registered for `bundleID`, ignoring copies that sit in a Trash.
    public static func installedURLs(bundleID: String) -> [URL] {
        guard let urls = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?
            .takeRetainedValue() as? [URL] else { return [] }
        return urls.filter { !isInTrash($0.path) }
    }

    /// True when an app with exactly this bundle ID is registered outside a Trash.
    public static func isInstalled(bundleID: String) -> Bool { !installedURLs(bundleID: bundleID).isEmpty }

    static func isInTrash(_ path: String) -> Bool {
        path.contains("/.Trash/") || path.contains("/.Trashes/")
    }
}
