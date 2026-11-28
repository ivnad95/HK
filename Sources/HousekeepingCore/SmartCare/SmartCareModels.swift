import Foundation

extension SmartCarePart {
    /// The module whose scanner (and whose ignore rules) this part reuses.
    public var module: ModuleID {
        switch self {
        case .cleanup: .cleanup
        case .duplicates: .myClutter
        case .leftovers: .applications
        case .privacy: .protection
        case .startup: .performance
        }
    }

    /// Parts whose findings can go to the Trash from Smart Care. Privacy and startup are insights
    /// only: they're counted here and acted on in their own modules.
    public var isRemovable: Bool { self == .cleanup || self == .duplicates || self == .leftovers }

    public var title: String {
        switch self {
        case .cleanup: "Cleanup"
        case .duplicates: "Duplicates"
        case .leftovers: "App Leftovers"
        case .privacy: "Privacy"
        case .startup: "Startup Items"
        }
    }

    /// The first review column of the combined result: one group per removable part.
    public var group: CategoryGroup {
        switch self {
        case .cleanup:
            CategoryGroup(id: "smartCare.cleanup", title: title, symbol: "bubbles.and.sparkles",
                          summary: "Caches, logs and other junk that apps rebuild on their own.")
        case .duplicates:
            CategoryGroup(id: "smartCare.duplicates", title: title, symbol: "square.on.square",
                          summary: "Exact copies of files in your home folder. One copy of every set always stays.")
        case .leftovers:
            CategoryGroup(id: "smartCare.leftovers", title: title, symbol: "puzzlepiece.extension",
                          summary: "Files of apps you've removed, and installers you no longer need.")
        case .privacy:
            CategoryGroup(id: "smartCare.privacy", title: title, symbol: "hand.raised",
                          summary: "Browser history, cookies and other traces.")
        case .startup:
            CategoryGroup(id: "smartCare.startup", title: title, symbol: "power",
                          summary: "Background items that start with your Mac.")
        }
    }
}

/// Browser traces Protection could clear (Smart Care only counts them).
public struct PrivacyInsight: Sendable, Equatable {
    /// Clearable rows (history, cookies, …) across browsers and profiles; saved passwords never count.
    public var traces = 0
    /// Sum of the rows' known item counts (sites, cookies, tabs, …).
    public var items = 0
    public var bytes: Int64 = 0
    /// Browsers with something to clear, in catalogue order.
    public var browsers: [String] = []
    /// Browsers whose data macOS didn't let Housekeeper read.
    public var locked: [String] = []

    public init() {}

    public init(_ reports: [BrowserReport]) {
        var names: [String] = []
        for report in reports {
            if report.needsFullDiskAccess, !locked.contains(report.name) { locked.append(report.name) }
            let clearable = report.traces.filter { $0.canSelect && !$0.kinds.contains(.passwords) }
            guard !clearable.isEmpty else { continue }
            traces += clearable.count
            items += clearable.reduce(0) { $0 + ($1.itemCount ?? 0) }
            bytes += clearable.reduce(0) { $0 + $1.bytes }
            if !names.contains(report.name) { names.append(report.name) }
        }
        browsers = names
    }
}

/// Background items that deserve a look in Performance (Smart Care only counts them).
public struct StartupInsight: Sendable, Equatable {
    public var total = 0
    /// Unsigned programs, or names that imitate Apple's.
    public var flagged = 0
    /// The program is missing, or the plist can't be read.
    public var broken = 0
    /// Items that are flagged or broken (each counted once).
    public var attention = 0
    /// A few of those items' apps (or labels), each once, for the card.
    public var names: [String] = []

    public init() {}

    public init(_ report: LaunchItemsReport) {
        total = report.items.count
        var needing: [LaunchItem] = []
        for item in report.items {
            let isBroken = item.problem != nil || (item.target.checkedPath != nil && !item.targetExists)
            if item.isFlagged { flagged += 1 }
            if isBroken { broken += 1 }
            if item.isFlagged || isBroken { needing.append(item) }
        }
        attention = needing.count
        var seen = Set<String>()
        names = Array(needing.map { $0.ownerName ?? $0.label }.filter { seen.insert($0).inserted }.prefix(3))
    }
}

/// What one part found. Removable parts fill `categories` (and `sets` for duplicates); insight
/// parts fill `privacy` or `startup`.
public struct SmartCarePartResult: Sendable {
    public var categories: [CategoryResult]
    public var sets: [ClutterSet]
    public var privacy: PrivacyInsight?
    public var startup: StartupInsight?
    /// Something in this part couldn't be read without Full Disk Access. Never a failure.
    public var needsFullDiskAccess: Bool
    public var note: String?

    public init(categories: [CategoryResult] = [], sets: [ClutterSet] = [], privacy: PrivacyInsight? = nil,
                startup: StartupInsight? = nil, needsFullDiskAccess: Bool = false, note: String? = nil) {
        self.categories = categories
        self.sets = sets
        self.privacy = privacy
        self.startup = startup
        self.needsFullDiskAccess = needsFullDiskAccess
        self.note = note
    }

    public var totalSize: Int64 { categories.reduce(0) { $0 + $1.totalSize } }
}

/// One scanning row: what a finished part found (before the combined de-duplication).
public struct SmartCarePartSummary: Sendable, Equatable, Identifiable {
    public var id: SmartCarePart { part }
    public let part: SmartCarePart
    public var bytes: Int64
    public var items: Int
    public var privacy: PrivacyInsight?
    public var startup: StartupInsight?
    public var needsFullDiskAccess: Bool
    public var note: String?
    public var seconds: Double

    public init(part: SmartCarePart, result: SmartCarePartResult, seconds: Double) {
        self.part = part
        bytes = result.totalSize
        items = result.categories.reduce(0) { $0 + $1.items.count }
        privacy = result.privacy
        startup = result.startup
        needsFullDiskAccess = result.needsFullDiskAccess
        note = result.note
        self.seconds = seconds
    }
}

/// Live progress of one Smart Care run, part by part.
public enum SmartCareEvent: Sendable, Equatable {
    case started(SmartCarePart)
    case finished(SmartCarePartSummary)
}

/// Everything one Smart Care run found.
public struct SmartCareReport: Sendable {
    /// The combined review (module `.smartCare`): removable parts only, de-duplicated.
    public var result: ModuleResult
    /// Duplicate sets, with members renamed to the combined items' IDs.
    public var sets: [ClutterSet]
    /// One per enabled part, in part order.
    public var summaries: [SmartCarePartSummary]
    /// Items found by more than one part, folded into one.
    public var merged: Int
    /// Items inside another listed item, dropped so nothing counts twice.
    public var nested: Int

    public func summary(_ part: SmartCarePart) -> SmartCarePartSummary? { summaries.first { $0.part == part } }
    public var privacy: PrivacyInsight? { summary(.privacy)?.privacy }
    public var startup: StartupInsight? { summary(.startup)?.startup }
    public var partsNeedingAccess: [SmartCarePart] { summaries.filter(\.needsFullDiskAccess).map(\.part) }
}
