import Foundation

public enum MaintenanceTaskID: String, Codable, CaseIterable, Sendable, Identifiable {
    case flushDNS, freeMemory, freePurgeable, reindexSpotlight, resetHomePermissions, speedUpMail, thinSnapshots
    public var id: String { rawValue }
}

/// Local, static explanation for a maintenance task (shown in its info sheet).
public struct MaintenanceTaskInfo: Sendable {
    public let id: MaintenanceTaskID
    public let title: String
    public let symbol: String
    public let summary: String
    public let whatItDoes: String
    public let whenItHelps: String
    public let risks: String
    public let needsAdmin: Bool
    /// Shown in the confirmation sheet in warning colours.
    public let warning: String?
}

public enum MaintenanceCatalog {
    public static func info(_ id: MaintenanceTaskID) -> MaintenanceTaskInfo {
        switch id {
        case .flushDNS:
            MaintenanceTaskInfo(
                id: id, title: "Flush DNS Cache", symbol: "network",
                summary: "Forget remembered website addresses so they're looked up fresh.",
                whatItDoes: "Your Mac remembers which server each website name points to. This clears that memory, so the next visit to every site asks the network again.",
                whenItHelps: "A site moved to a new server, a VPN or network change left some sites unreachable, or you edited your hosts file.",
                risks: "None to your data. The first visit to each site afterwards may take a fraction of a second longer. Needs your administrator password.",
                needsAdmin: true, warning: nil)
        case .freeMemory:
            MaintenanceTaskInfo(
                id: id, title: "Free Up RAM", symbol: "memorychip",
                summary: "Drop the copies of files macOS keeps in memory, so more memory shows as free.",
                whatItDoes: "macOS keeps recently used files in memory as a cache (\"Cached\" in the menu bar). This runs macOS's own purge tool, which drops that cache at once. Memory that apps are using is not touched.",
                whenItHelps: "Before starting something that wants a lot of memory at once, such as a virtual machine, or to see how much memory your apps really use. It rarely makes a Mac faster: macOS drops this cache by itself the moment apps need the room. To really free memory, quit apps you aren't using.",
                risks: "None to your data. Files you open next load from disk again, so the Mac can feel slower for a minute, and macOS refills the cache as you work. Needs your administrator password unless Housekeeper's helper is on.",
                needsAdmin: true, warning: nil)
        case .freePurgeable:
            MaintenanceTaskInfo(
                id: id, title: "Free Up Purgeable Space", symbol: "externaldrive.badge.minus",
                summary: "Ask macOS to release space it's holding as purgeable now, instead of later.",
                whatItDoes: "macOS keeps some space as \"purgeable\": local Time Machine snapshots and other data it can drop when the disk gets full. This asks macOS to thin local snapshots now, up to the estimated purgeable amount.",
                whenItHelps: "An installer or a large copy refuses to start because Finder's free-space number is lower than the space macOS says it could make available.",
                risks: "Thinned snapshots are gone: you can no longer restore files from those hourly local copies. Backups on your Time Machine disk are not touched. macOS decides how much it actually frees.",
                needsAdmin: false, warning: "May remove local snapshots.")
        case .reindexSpotlight:
            MaintenanceTaskInfo(
                id: id, title: "Reindex Spotlight", symbol: "magnifyingglass",
                summary: "Rebuild the search index of your startup disk from scratch.",
                whatItDoes: "Erases Spotlight's index for the startup disk and lets macOS build it again in the background.",
                whenItHelps: "Spotlight or Finder search misses files you know exist, or shows files that are long gone.",
                risks: "Search results are incomplete until rebuilding finishes, which can take an hour or more, with extra fan and battery use meanwhile. Needs your administrator password.",
                needsAdmin: true, warning: "Search is incomplete until rebuilt.")
        case .resetHomePermissions:
            MaintenanceTaskInfo(
                id: id, title: "Repair Home Folder Permissions", symbol: "person.badge.key",
                summary: "Restore the standard owner and access rights on your home folder.",
                whatItDoes: "Uses macOS's own disk utility to reset ownership and access rights of the files in your home folder to their defaults.",
                whenItHelps: "Apps or Finder keep asking for permission, or report that files in your home folder are locked or can't be saved.",
                risks: "Custom sharing rights you set on purpose inside your home folder are reset. It may take several minutes on a large home folder. Needs your administrator password.",
                needsAdmin: true, warning: "Resets home folder permissions.")
        case .speedUpMail:
            MaintenanceTaskInfo(
                id: id, title: "Speed Up Mail", symbol: "envelope",
                summary: "Compact Mail's message index while Mail is closed.",
                whatItDoes: "Mail keeps an index database of all your messages. Over time it collects unused space. This compacts it (SQLite VACUUM), which keeps every message and setting.",
                whenItHelps: "Mail feels slow when switching mailboxes or searching.",
                risks: "Runs only while Mail is quit; Mail must stay closed until it finishes. Needs Full Disk Access to reach Mail's data.",
                needsAdmin: false, warning: "Keep Mail closed until it finishes.")
        case .thinSnapshots:
            MaintenanceTaskInfo(
                id: id, title: "Thin Time Machine Snapshots", symbol: "clock.arrow.circlepath",
                summary: "Remove the local Time Machine snapshots stored on your startup disk.",
                whatItDoes: "Time Machine keeps hourly snapshots on your startup disk while the backup disk is away. This asks macOS to thin them as far as it can, which deletes them.",
                whenItHelps: "You need the space now and your Time Machine backup disk is up to date.",
                risks: "Local snapshots are deleted and can't be restored from afterwards. Backups on your Time Machine disk are not affected.",
                needsAdmin: false, warning: "This deletes local snapshots.")
        }
    }

    public static var all: [MaintenanceTaskInfo] { MaintenanceTaskID.allCases.map(info) }
}
