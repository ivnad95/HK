import Foundation

/// System caches and logs when Housekeeper's helper is on: the same categories, actionable, with text that says how.
/// Items stay risk `review`, so they are never preselected.
extension CleanupCatalog {
    static func systemCaches(privileged: Bool) -> CategoryInfo {
        guard privileged else { return systemCaches }
        return CategoryInfo(
            id: systemCaches.id, group: systemJunk, title: systemCaches.title, symbol: systemCaches.symbol,
            explanation: "Caches shared by every account on this Mac, in /Library/Caches. Most belong to macOS and its services, which rebuild them, but check each one: nothing here is selected for you. HouseKeeper's helper moves the ones you choose to your \(TrashWording.name), and Undo puts them back.",
            actionable: true)
    }

    static func systemLogs(privileged: Bool) -> CategoryInfo {
        guard privileged else { return systemLogs }
        return CategoryInfo(
            id: systemLogs.id, group: systemJunk, title: systemLogs.title, symbol: systemLogs.symbol,
            explanation: "Logs written by macOS and system services in /Library/Logs and /private/var/log. Nothing needs old logs to work, but they can help when you investigate a problem, so nothing here is selected for you. HouseKeeper's helper moves the ones you choose to your \(TrashWording.name), and Undo puts them back.",
            actionable: true)
    }
}
