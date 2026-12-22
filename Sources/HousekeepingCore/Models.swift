import Foundation

/// The app's modules, in sidebar order.
public enum ModuleID: String, Codable, Sendable, CaseIterable, Identifiable {
    case smartCare, cleanup, protection, performance, applications, myClutter, spaceLens
    public var id: String { rawValue }
}

/// `safe` items are preselected; `review` items are listed but never preselected.
public enum Risk: String, Codable, Sendable { case safe, review }

/// Why a category (or part of it) couldn't be read or acted on.
public enum PermissionNeed: String, Codable, Sendable {
    /// Grant Full Disk Access to read this.
    case fullDiskAccess
    /// Root-owned; listed only (no privileged helper in v1).
    case administrator
}

/// A results card / first review column.
public struct CategoryGroup: Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let symbol: String
    public let summary: String

    public init(id: String, title: String, symbol: String, summary: String) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.summary = summary
    }
}

/// Static description of a category: title, explanation (local text), whether it can be acted on.
public struct CategoryInfo: Hashable, Sendable, Identifiable {
    public let id: String
    public let group: CategoryGroup
    public let title: String
    public let symbol: String
    public let explanation: String
    /// False for list-only categories (root-owned, or excluded from removal by design).
    public let actionable: Bool

    public init(id: String, group: CategoryGroup, title: String, symbol: String, explanation: String, actionable: Bool) {
        self.id = id
        self.group = group
        self.title = title
        self.symbol = symbol
        self.explanation = explanation
        self.actionable = actionable
    }
}

/// One reviewable thing: usually a top-level folder or file inside a category root.
public struct ScanItem: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    /// The category root this item was found in; the path guard keeps actions inside it.
    public let allowedRoot: URL
    public var title: String
    public var detail: String?
    public var allocatedSize: Int64
    public var logicalSize: Int64
    public let category: String
    public var ownerBundleID: String?
    public var ownerName: String?
    public var risk: Risk
    public var lastUsed: Date?
    public var isDirectory: Bool
    /// False when the item is listed for information only.
    public var canTrash: Bool
    /// Initial (recommended) selection. The UI tracks live selection separately.
    public var selected: Bool
    /// M18: bytes that may stay on disk after the Trash is emptied (other hard links, APFS clones). An upper bound.
    public var sharedSize: Int64 = 0
    /// M18: an open owner app keeps writing into a moved cache, so it's held back while that app runs (checked again
    /// right before moving; see `OpenOwners`).
    public var quitOwnerFirst = false
    /// M24: the project this item serves when it lives elsewhere (Xcode's build data); the work-in-progress check
    /// looks there instead of at the item's own path.
    public var project: String?
    /// WP4: short explanation of how the dependency or build artifact is recreated after removal.
    public var rebuildHint: String? = nil

    public init(
        url: URL, allowedRoot: URL, title: String? = nil, detail: String? = nil,
        allocatedSize: Int64, logicalSize: Int64, category: String,
        ownerBundleID: String? = nil, ownerName: String? = nil, risk: Risk,
        lastUsed: Date? = nil, isDirectory: Bool, canTrash: Bool
    ) {
        self.url = url
        self.allowedRoot = allowedRoot
        self.title = title ?? url.lastPathComponent
        self.detail = detail
        self.allocatedSize = allocatedSize
        self.logicalSize = logicalSize
        self.category = category
        self.ownerBundleID = ownerBundleID
        self.ownerName = ownerName
        self.risk = risk
        self.lastUsed = lastUsed
        self.isDirectory = isDirectory
        self.canTrash = canTrash
        self.selected = canTrash && risk == .safe
    }
}

public struct CategoryResult: Identifiable, Sendable {
    public var id: String { info.id }
    public let info: CategoryInfo
    public var items: [ScanItem]
    public var needsPermission: PermissionNeed?
    /// Sub-folders that couldn't be read (sizes may be understated).
    public var unreadableCount: Int
    /// Optional status line, e.g. "Managed by macOS".
    public var note: String?
    /// M18: a placeholder in a partial result; the category is still being measured.
    public var isMeasuring = false

    public var totalSize: Int64 { items.reduce(0) { $0 + $1.allocatedSize } }

    public init(info: CategoryInfo, items: [ScanItem] = [], needsPermission: PermissionNeed? = nil,
                unreadableCount: Int = 0, note: String? = nil) {
        self.info = info
        self.items = items
        self.needsPermission = needsPermission
        self.unreadableCount = unreadableCount
        self.note = note
    }
}

public struct ModuleResult: Sendable {
    public let module: ModuleID
    public var categories: [CategoryResult]
    public let startedAt: Date
    public let finishedAt: Date
    public var wasCancelled: Bool

    public init(module: ModuleID, categories: [CategoryResult], startedAt: Date, finishedAt: Date, wasCancelled: Bool = false) {
        self.module = module
        self.categories = categories
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.wasCancelled = wasCancelled
    }

    public var totalSize: Int64 { categories.reduce(0) { $0 + $1.totalSize } }
    public var allItems: [ScanItem] { categories.flatMap(\.items) }
    /// M18: some categories are still being measured (see `ScanProgress.partial`).
    public var isPartial: Bool { categories.contains(where: \.isMeasuring) }

    /// The categories still measuring here, taken from `newer`. Everything else stays as it is, so items the user
    /// moved meanwhile don't come back.
    public func filling(from newer: ModuleResult) -> ModuleResult {
        var merged = self
        for index in merged.categories.indices where merged.categories[index].isMeasuring {
            if let fresh = newer.categories.first(where: { $0.id == merged.categories[index].id }) {
                merged.categories[index] = fresh
            }
        }
        return ModuleResult(module: module, categories: merged.categories, startedAt: startedAt,
                            finishedAt: newer.finishedAt, wasCancelled: newer.wasCancelled)
    }

    /// Groups in first-seen order.
    public var groups: [CategoryGroup] {
        var seen = Set<String>()
        return categories.compactMap { seen.insert($0.info.group.id).inserted ? $0.info.group : nil }
    }

    public func categories(in group: CategoryGroup) -> [CategoryResult] {
        categories.filter { $0.info.group.id == group.id }
    }
}

/// M26 P19: what the results and review screens read on every body, built once per result instead of flattening
/// `categories` on each read. `SelectionSummary` is the per-selection half.
public struct ResultIndex: Sendable {
    /// One item that can go to the Trash, as listed in one category (an item may be listed in more than one).
    public struct Listing: Sendable {
        public let item: ScanItem
        public let categoryID: String
        public let groupID: String
    }

    public let allItems: [ScanItem]
    /// IDs of everything listed.
    public let ids: Set<String>
    public let itemsByGroup: [String: [ScanItem]]
    public let sizeByGroup: [String: Int64]
    /// How many listed items can go to the Trash, per category and per group.
    public let actionableByCategory: [String: Int]
    public let actionableByGroup: [String: Int]
    /// Every actionable listing in result order; the selection summary walks only these.
    public let listings: [Listing]
    /// Where each actionable ID is listed (indices into `listings`).
    public let listingsByID: [String: [Int]]

    public static let empty = ResultIndex(nil)

    public init(_ result: ModuleResult?) {
        var allItems: [ScanItem] = []
        var itemsByGroup: [String: [ScanItem]] = [:]
        var sizeByGroup: [String: Int64] = [:]
        var actionableByCategory: [String: Int] = [:]
        var actionableByGroup: [String: Int] = [:]
        var listings: [Listing] = []
        var listingsByID: [String: [Int]] = [:]
        for category in result?.categories ?? [] {
            let groupID = category.info.group.id
            allItems += category.items
            itemsByGroup[groupID, default: []] += category.items
            sizeByGroup[groupID, default: 0] += category.totalSize
            actionableByCategory[category.id] = 0
            actionableByGroup[groupID, default: 0] += 0
            for item in category.items where item.canTrash {
                actionableByCategory[category.id, default: 0] += 1
                actionableByGroup[groupID, default: 0] += 1
                listingsByID[item.id, default: []].append(listings.count)
                listings.append(Listing(item: item, categoryID: category.id, groupID: groupID))
            }
        }
        self.allItems = allItems
        self.ids = Set(allItems.map(\.id))
        self.itemsByGroup = itemsByGroup
        self.sizeByGroup = sizeByGroup
        self.actionableByCategory = actionableByCategory
        self.actionableByGroup = actionableByGroup
        self.listings = listings
        self.listingsByID = listingsByID
    }

    /// One entry per selected ID that can go to the Trash, in result order.
    public func selectedItems(_ selection: Set<String>) -> [ScanItem] {
        var seen = Set<String>()
        return listings.lazy.map(\.item).filter { selection.contains($0.id) && seen.insert($0.id).inserted }
    }
}

/// M26 P19: how many items are selected, their size and the per-category and per-group selected counts. Built once
/// per result (one pass over the actionable listings) and then updated per selection change in O(changed IDs), so
/// every reader is O(1) and a checkbox toggle costs its own listings, not the whole result.
public struct SelectionSummary: Sendable {
    /// Selected IDs that can go to the Trash (an item listed twice counts once).
    public private(set) var count = 0
    public private(set) var size: Int64 = 0
    public private(set) var selectedByCategory: [String: Int] = [:]
    public private(set) var selectedByGroup: [String: Int] = [:]

    public static let empty = SelectionSummary()

    private init() {}

    public init(index: ResultIndex, selection: Set<String>) {
        var seen = Set<String>()
        for listing in index.listings where selection.contains(listing.item.id) {
            selectedByCategory[listing.categoryID, default: 0] += 1
            selectedByGroup[listing.groupID, default: 0] += 1
            if seen.insert(listing.item.id).inserted {
                count += 1
                size += listing.item.allocatedSize
            }
        }
    }

    /// The summary after `old` became `new` (IDs with no actionable listing change nothing).
    public func updated(index: ResultIndex, from old: Set<String>, to new: Set<String>) -> SelectionSummary {
        var next = self
        for id in new.subtracting(old) { next.apply(index, id, by: 1) }
        for id in old.subtracting(new) { next.apply(index, id, by: -1) }
        return next
    }

    private mutating func apply(_ index: ResultIndex, _ id: String, by delta: Int) {
        guard let positions = index.listingsByID[id], let first = positions.first else { return }
        count += delta
        size += Int64(delta) * index.listings[first].item.allocatedSize
        for position in positions {
            let listing = index.listings[position]
            selectedByCategory[listing.categoryID, default: 0] += delta
            selectedByGroup[listing.groupID, default: 0] += delta
        }
    }
}

/// Folds a set of items so a folder and something inside it aren't counted (or moved) twice: the way
/// `TrashService.moveToTrash` and `CleanupReceipt` fold nested requests. Keeps the first spelling of an item.
public enum ScanItemFolding {
    public static func outermost(_ items: [ScanItem]) -> [ScanItem] {
        var keptPaths = Set<String>()
        var kept: [ScanItem] = []
        // Shortest paths first, so a parent is always seen before its children.
        for item in items.sorted(by: { $0.url.path.count < $1.url.path.count }) {
            let path = PathUtils.normalize(item.url.path)
            var ancestor = (path as NSString).deletingLastPathComponent
            var nested = false
            while ancestor.count > 1 {
                if keptPaths.contains(ancestor) { nested = true; break }
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            if nested || !keptPaths.insert(path).inserted { continue }
            kept.append(item)
        }
        return kept
    }
}

/// Thread-safe progress + cancellation shared between a scan and the UI.
public final class ScanProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var path = ""
    private var visited = 0
    private var cancelled = false
    private var partialResult: ModuleResult?
    private var partialVersion = 0

    public init() {}

    /// M18: results so far, while slow categories are still measuring; `version` grows with each update.
    public var partial: (result: ModuleResult, version: Int)? {
        lock.withLock { partialResult.map { ($0, partialVersion) } }
    }

    public func publish(partial result: ModuleResult) {
        lock.withLock {
            partialResult = result
            partialVersion += 1
        }
    }

    public var currentPath: String { lock.withLock { path } }
    public var itemsVisited: Int { lock.withLock { visited } }
    public var isCancelled: Bool { lock.withLock { cancelled } }

    public func cancel() {
        BenchSignposts.event("scan.cancel")
        lock.withLock { cancelled = true }
    }

    public func record(path newPath: String, items: Int) {
        lock.withLock {
            path = newPath
            visited += items
        }
    }
}
