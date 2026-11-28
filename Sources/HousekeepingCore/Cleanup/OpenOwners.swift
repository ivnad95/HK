import Foundation

/// M18: an open app keeps writing into a cache that was moved, so the space doesn't come back and the app can
/// misbehave. One rule for Cleanup, Smart Care and the menu-bar clean: such items aren't ticked when found
/// (`CleanupContext.measure`), and they're held back if their app is still open right before moving.
public enum OpenOwners {
    public static func note(_ owner: String?) -> String {
        "\(owner ?? "Its app") is open · quit it first"
    }

    public static func heldBackReason(_ owner: String?) -> String {
        "\(owner ?? "Its app") was open, so this was left in place. Quit the app and try again."
    }

    /// Items whose owner app is running now (`openApps`: bundle IDs, any case).
    public static func heldBack(_ items: [ScanItem], openApps: Set<String>) -> [(item: ScanItem, reason: String)] {
        let open = Set(openApps.map { $0.lowercased() })
        return items.compactMap { item in
            guard item.quitOwnerFirst, let owner = item.ownerBundleID?.lowercased(), open.contains(owner) else { return nil }
            return (item, heldBackReason(item.ownerName))
        }
    }

    /// The running apps among the items' owners, for a "Quit them first" offer: bundle ID and name, sorted by name.
    public static func apps(of items: [ScanItem], openApps: Set<String>) -> [(bundleID: String, name: String)] {
        var seen = Set<String>()
        return heldBack(items, openApps: openApps).compactMap { held in
            guard let id = held.item.ownerBundleID, seen.insert(id.lowercased()).inserted else { return nil }
            return (id, held.item.ownerName ?? id)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Short local texts shared by Cleanup sources.
enum CleanupText {
    /// "Unchanged for 5 months" when past `threshold`, else "Used in the last 30 days".
    static func age(idle: TimeInterval, threshold: TimeInterval) -> String {
        if idle >= threshold { return "Unchanged for " + duration(idle) }
        return "Used in the last " + duration(threshold)
    }

    /// Rounded to whole days, months or years ("5 months"), localised.
    static func duration(_ interval: TimeInterval) -> String {
        let days = max(1, interval / 86_400)
        var components = DateComponents()
        if days >= 365 { components.year = Int((days / 365.25).rounded()) }
        else if days >= 60 { components.month = Int((days / 30.44).rounded()) }
        else { components.day = Int(days.rounded()) }
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        return formatter.string(from: components) ?? ""
    }
}
