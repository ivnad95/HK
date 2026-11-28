import Foundation

/// Pure decisions about the companion's presence.
public enum CompanionPolicy {
    /// The Dock icon hides only while the menu-bar icon is shown, so Housekeeper always stays reachable.
    public static func showsDockIcon(_ settings: AppSettings) -> Bool {
        settings.showDockIcon || !settings.menuBar.showMenuBarExtra
    }

    /// Status monitoring runs only while something uses it: the menu-bar icon or a notification.
    public static func needsMonitoring(_ settings: AppSettings) -> Bool {
        let n = settings.notifications
        return settings.menuBar.showMenuBarExtra
            || n.smartCareReminder || n.trashTooLarge || n.lowDiskSpace || n.lowMemory || n.driveConnected
    }
}

extension CompanionPolicy {
    /// What the menu-bar icon shows: a quiet house, a filled one while the app is working (Quick Clean scanning or
    /// cleaning in the panel, or any `AppModel.activity`: a scan, a clean or Finder emptying the Trash from the main
    /// window), or a badge while something needs a look (less than a tenth of the disk left, critical memory
    /// pressure, or the Trash over its threshold when that alert is on).
    public enum MenuBarIcon: Sendable, Equatable {
        case idle, busy, attention

        public var symbol: String {
            switch self {
            case .idle: "house.and.flag"
            case .busy: "house.and.flag.fill"
            case .attention: "house.badge.exclamationmark"
            }
        }

        public var label: String {
            switch self {
            case .idle: "Housekeeper"
            case .busy: "Housekeeper, working"
            case .attention: "Housekeeper, needs a look"
            }
        }
    }

    /// Less than this share of the disk left counts as low (the sidebar ring uses the same share).
    public static let lowDiskFraction = 0.1

    public static func icon(busy: Bool, disk: DiskStatus?, memory: MemoryPressure, trash: TrashStatus?,
                            alerts: NotificationSettings) -> MenuBarIcon {
        if busy { return .busy }
        // Low by share, or below the low-space alert's own threshold when that alert is on.
        let lowDisk = disk.map {
            ($0.total > 0 && Double($0.available) / Double($0.total) < lowDiskFraction)
                || (alerts.lowDiskSpace && $0.available < alerts.lowDiskThresholdBytes)
        } ?? false
        let bigTrash = alerts.trashTooLarge && (trash?.bytes ?? 0) >= alerts.trashThresholdBytes
        return lowDisk || memory == .critical || bigTrash ? .attention : .idle
    }
}
