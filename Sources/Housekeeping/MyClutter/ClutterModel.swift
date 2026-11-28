import AppKit
import HousekeepingCore
import SwiftUI

/// My Clutter state beyond the shared `ModuleFlow`: the target folder, the rich scan report
/// (facets, duplicate sets, similar groups) and the review filters.
@MainActor @Observable
final class ClutterModel {
    let roots: Roots
    private let settingsStore: SettingsStore
    /// The folder to look in. Defaults to home (re-based under HK_ROOT in development).
    private(set) var target: URL
    var targetError: String?
    private(set) var report: ClutterReport?

    // Review filters.
    var sizeBand: SizeBand?
    var accessAge: AccessAge = .any
    var freshOnly = false
    var recentOnly = false
    /// Short-lived hint, e.g. when a click on the last copy of a set was refused.
    private(set) var notice: String?
    private var noticeTask: Task<Void, Never>?

    static let freshDays = 90.0
    static let recentDays = 30.0

    /// M19: fingerprints and full hashes of unchanged files from earlier scans (shared with Smart Care).
    private let memo: ContentMemo?

    init(roots: Roots, settingsStore: SettingsStore, memo: ContentMemo? = nil) {
        self.roots = roots
        self.settingsStore = settingsStore
        self.memo = memo
        target = roots.home
    }

    /// Creates the module's flow. Its selection always keeps one member of every set.
    func makeFlow(trash: TrashService, history: HistoryStore) -> ModuleFlow {
        let flow = ModuleFlow(module: .myClutter, trash: trash, history: history) { [self] progress in
            await self.scan(progress)
        }
        flow.selectionConstraint = { [weak self, weak flow] old, proposed in
            guard let self, let report = self.report, !report.sets.isEmpty else { return proposed }
            let present = flow.map { Set(($0.result?.allItems ?? []).map(\.id)) }
            return ClutterSelection.constrain(old: old, proposed: proposed, sets: report.sets, present: present)
        }
        // Last check before moving: never let the final remaining copy of a set go, also not inside a ticked
        // Downloads folder (M22 D1: the same rule as Smart Care's).
        flow.holdBack = { [weak self, weak flow] items in
            guard let self, let report = self.report else { return [] }
            return SmartCareSelection.heldBack(items, sets: report.sets, listed: flow?.result?.allItems ?? [])
                .map { ($0, SmartCareSelection.heldBackReason) }
        }
        return flow
    }

    private func scan(_ progress: ScanProgress) async -> ModuleResult {
        var scanner = ClutterScanner(roots: roots, target: target, ignore: settingsStore.settings.ignoreRules)
        scanner.memo = memo
        let report = await scanner.scan(progress: progress)
        memo?.saveInBackground() // after the scan (it never writes while scanning), without holding up the result
        if !report.result.wasCancelled {
            self.report = report
            sizeBand = nil
            accessAge = .any
            freshOnly = false
            recentOnly = false
        }
        return report.result
    }

    // MARK: Target folder

    var isHomeTarget: Bool { PathUtils.normalize(target.path) == PathUtils.normalize(roots.home.path) }

    var targetDisplay: String {
        isHomeTarget ? "Home folder" : Format.path(target.path, roots: roots)
    }

    func chooseTarget() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = target
        panel.prompt = "Choose"
        panel.message = "Choose the folder My Clutter should look in."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setTarget(url)
    }

    func setTarget(_ url: URL) {
#if HOUSEKEEPER_DEV
        // With a development root, never point a scan (and so a later action) at real files.
        if roots.isOverridden {
            let root = PathUtils.realPath(roots.root.path) ?? roots.root.path
            guard let real = PathUtils.realPath(url.path), PathUtils.isInside(real, root) else {
                targetError = "A development root is active. Choose a folder inside \(roots.root.path)."
                return
            }
        }
#endif
        target = url
        targetError = nil
    }

    func useHome() {
        target = roots.home
        targetError = nil
    }

    // MARK: Review helpers

    func facet(_ item: ScanItem) -> ClutterFacet? { report?.facets[item.id] }

    /// Items of a flat category (Large & Old, Downloads, Not Downloaded) after search, sort and facets.
    func visibleItems(_ category: CategoryResult, flow: ModuleFlow) -> [ScanItem] {
        let items = flow.visibleItems(of: category)
        guard category.info.group.id == ClutterCatalog.large.id else { return items }
        return items.filter { item in
            let facet = report?.facets[item.id]
            return (sizeBand == nil || facet?.sizeBand == sizeBand) && accessAge.matches(facet?.lastAccess)
        }
    }

    struct Section: Identifiable {
        let group: ClutterSet
        let items: [ScanItem]
        var id: String { group.id }
    }

    /// Duplicate sets or similar-image groups of a category, after search, sort and the date filters.
    func sections(_ category: CategoryResult, flow: ModuleFlow) -> [Section] {
        guard let report else { return [] }
        let byID = Dictionary(category.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let query = flow.search.trimmingCharacters(in: .whitespaces)
        let now = Date()
        let window: Double? = category.info.group.id == ClutterCatalog.duplicates.id
            ? (freshOnly ? Self.freshDays : nil) : (recentOnly ? Self.recentDays : nil)
        let sections = report.sets(in: category.id).compactMap { set -> Section? in
            if let window, now.timeIntervalSince(set.newest) > window * 86_400 { return nil }
            let items = set.members.compactMap { byID[$0] }
            guard !items.isEmpty else { return nil }
            if !query.isEmpty, !items.contains(where: {
                $0.title.localizedCaseInsensitiveContains(query) || $0.url.path.localizedCaseInsensitiveContains(query)
            }) { return nil }
            return Section(group: set, items: items)
        }
        switch flow.sort {
        case .size: return sections.sorted { $0.group.reclaimable > $1.group.reclaimable }
        case .name: return sections.sorted { $0.group.title.localizedStandardCompare($1.group.title) == .orderedAscending }
        case .date: return sections.sorted { $0.group.newest > $1.group.newest }
        }
    }

    /// Toggles an item; explains when the rule "one copy always stays" refused the click.
    func toggle(_ item: ScanItem, flow: ModuleFlow) {
        let wasSelected = flow.isSelected(item)
        flow.toggle(item)
        if item.canTrash && !wasSelected && !flow.isSelected(item) {
            show(notice: "One copy always stays. To remove this one, first unselect a copy to keep instead.")
        }
    }

    /// Select controls in the review act on what's shown, never on hidden or filtered items.
    func select(_ items: [ScanItem], flow: ModuleFlow) {
        flow.selection.formUnion(items.filter(\.canTrash).map(\.id))
    }

    func deselect(_ items: [ScanItem], flow: ModuleFlow) {
        flow.selection.subtract(items.map(\.id))
    }

    private func show(notice text: String) {
        notice = text
        Announce.post(text) // gone after 6 s, too soon to find with VoiceOver (M22 VO-1)
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { notice = nil }
        }
    }
}
