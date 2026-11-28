import Foundation

/// Builds Smart Care's one combined review from the removable parts. Pure: no file-system writes,
/// only `realpath` on parent folders to compare locations.
///
/// Rules:
/// - Category IDs are prefixed with the part (`cleanup.userCaches`), so they're unique; each part
///   becomes one group (the first review column).
/// - The same location found by two parts is listed once, where the first part (in part order)
///   put it, with the most careful verdict of all of them: `review` wins over `safe`, and it can
///   only be moved or preselected if every part agrees.
/// - An item inside another listed item is dropped, so no byte counts twice.
/// - Preselected = `risk == .safe && selected && canTrash`. Everything else starts unselected.
/// - Each item keeps its own `allowedRoot` (the Trash path guard needs it).
public enum SmartCareCombiner {
    public struct Output: Sendable {
        public var result: ModuleResult
        public var sets: [ClutterSet]
        public var merged: Int
        public var nested: Int
    }

    private struct Entry {
        let part: SmartCarePart
        let category: String
        var item: ScanItem
        let key: String
        var alsoFoundBy: [SmartCarePart] = []

        /// Another part listed the same location: keep one entry with the most careful verdict.
        mutating func fold(_ other: ScanItem, from otherPart: SmartCarePart) {
            if other.risk == .review { item.risk = .review }
            item.canTrash = item.canTrash && other.canTrash
            item.selected = item.selected && other.selected
            if otherPart != part, !alsoFoundBy.contains(otherPart) { alsoFoundBy.append(otherPart) }
        }
    }

    public static func combine(_ outputs: [SmartCarePart: SmartCarePartResult], ignore: [IgnoreRule] = [],
                               startedAt: Date, finishedAt: Date, cancelled: Bool = false) -> Output {
        var keys = LocationKeys()
        var infos: [(part: SmartCarePart, original: CategoryResult, info: CategoryInfo)] = []
        var entries: [Entry] = []
        var primaryByKey: [String: Int] = [:]
        var merged = 0

        for part in SmartCarePart.allCases where part.isRemovable {
            guard let output = outputs[part] else { continue }
            for category in output.categories {
                let info = CategoryInfo(id: "\(part.rawValue).\(category.info.id)", group: part.group,
                                        title: category.info.title, symbol: category.info.symbol,
                                        explanation: category.info.explanation, actionable: category.info.actionable)
                infos.append((part, category, info))
                for item in category.items where !isIgnored(item, part: part, rules: ignore) {
                    let key = keys.key(item.url.path)
                    if let primary = primaryByKey[key] {
                        entries[primary].fold(item, from: part)
                        merged += 1
                    } else {
                        primaryByKey[key] = entries.count
                        entries.append(Entry(part: part, category: info.id, item: item, key: key))
                    }
                }
            }
        }

        // Ancestors first: shorter keys can't be inside longer ones.
        var keptKeys = Set<String>()
        var survivors = Set<Int>()
        var nested = 0
        for index in entries.indices.sorted(by: { entries[$0].key.count < entries[$1].key.count }) {
            if hasAncestor(entries[index].key, in: keptKeys) { nested += 1; continue }
            keptKeys.insert(entries[index].key)
            survivors.insert(index)
        }

        var itemsByCategory: [String: [ScanItem]] = [:]
        var idByKey: [String: String] = [:]
        for index in entries.indices where survivors.contains(index) {
            let entry = entries[index]
            let item = relabel(entry)
            idByKey[entry.key] = item.id
            itemsByCategory[entry.category, default: []].append(item)
        }

        var categories: [CategoryResult] = []
        for (_, original, info) in infos {
            let items = (itemsByCategory[info.id] ?? []).sorted { $0.allocatedSize > $1.allocatedSize }
            let needsAccess = original.needsPermission == .fullDiskAccess
            guard !items.isEmpty || needsAccess else { continue }
            categories.append(CategoryResult(info: info, items: items, needsPermission: original.needsPermission,
                                             unreadableCount: original.unreadableCount, note: original.note))
        }

        let sets = (outputs[.duplicates]?.sets ?? []).map { set in
            ClutterSet(id: set.id, kind: set.kind, category: "\(SmartCarePart.duplicates.rawValue).\(set.category)",
                       members: set.members.map { idByKey[keys.key($0)] ?? $0 }, newest: set.newest,
                       reclaimable: set.reclaimable, title: set.title)
        }
        let result = ModuleResult(module: .smartCare, categories: categories, startedAt: startedAt,
                                  finishedAt: finishedAt, wasCancelled: cancelled)
        return Output(result: result, sets: sets, merged: merged, nested: nested)
    }

    /// The part's own module rules apply, and so do rules added from Smart Care's review.
    static func isIgnored(_ item: ScanItem, part: SmartCarePart, rules: [IgnoreRule]) -> Bool {
        guard !rules.isEmpty else { return false }
        return rules.excludes(module: part.module, path: item.url.path, ownerBundleID: item.ownerBundleID)
            || rules.excludes(module: .smartCare, path: item.url.path, ownerBundleID: item.ownerBundleID)
    }

    /// Rules handed to a part's scanner: its module's own, plus Smart Care's re-addressed to that module.
    public static func rules(for part: SmartCarePart, from rules: [IgnoreRule]) -> [IgnoreRule] {
        rules.filter { $0.module == part.module }
            + rules.filter { $0.module == .smartCare }.map { IgnoreRule(module: part.module, target: $0.target) }
    }

    private static func hasAncestor(_ key: String, in kept: Set<String>) -> Bool {
        guard !kept.isEmpty else { return false }
        var ancestor = (key as NSString).deletingLastPathComponent
        while ancestor.count > 1 {
            if kept.contains(ancestor) { return true }
            ancestor = (ancestor as NSString).deletingLastPathComponent
        }
        return false
    }

    private static func relabel(_ entry: Entry) -> ScanItem {
        let item = entry.item
        var detail = item.detail
        if !entry.alsoFoundBy.isEmpty {
            let note = "Also found by " + entry.alsoFoundBy.map(\.title).joined(separator: " and ")
            detail = detail.map { "\($0) · \(note)" } ?? note
        }
        var copy = ScanItem(url: item.url, allowedRoot: item.allowedRoot, title: item.title, detail: detail,
                            allocatedSize: item.allocatedSize, logicalSize: item.logicalSize, category: entry.category,
                            ownerBundleID: item.ownerBundleID, ownerName: item.ownerName, risk: item.risk,
                            lastUsed: item.lastUsed, isDirectory: item.isDirectory, canTrash: item.canTrash)
        copy.selected = item.selected && item.risk == .safe && item.canTrash
        copy.sharedSize = item.sharedSize
        copy.quitOwnerFirst = item.quitOwnerFirst
        return copy
    }
}

/// Compares items by location: the parent folder's real path plus the item's own name, so
/// `/tmp/x` and `/private/tmp/x` match while a symlink item stays itself. Parents are cached.
struct LocationKeys {
    private var realParents: [String: String] = [:]

    mutating func key(_ path: String) -> String {
        let normalized = PathUtils.normalize(path)
        guard normalized != "/" else { return normalized }
        let parent = (normalized as NSString).deletingLastPathComponent
        let real: String
        if let cached = realParents[parent] {
            real = cached
        } else {
            real = PathUtils.realPath(parent) ?? parent
            realParents[parent] = real
        }
        return PathUtils.join(real, (normalized as NSString).lastPathComponent)
    }
}