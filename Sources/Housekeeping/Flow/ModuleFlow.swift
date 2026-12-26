import HousekeepingCore
import SwiftUI

/// State machine for one module: landing → scanning → results → review → acting → summary.
@MainActor @Observable
final class ModuleFlow {
    enum Phase: Equatable { case landing, scanning, results, review, acting, summary }
    enum SortKey: String, CaseIterable { case size = "Size", name = "Name", date = "Date" }
    enum SelectionState { case none, some, all }

    let module: ModuleID
    /// Presentation override for a flow that reuses a module's scanner (Space Plan uses Smart Care's).
    var style: ModuleStyle?
    private let scanner: @Sendable (ScanProgress) async -> ModuleResult
    private let trash: TrashService
    private let history: HistoryStore

    var phase: Phase = .landing
    var result: ModuleResult? {
        didSet {
            index = ResultIndex(result)
            summary = SelectionSummary(index: index, selection: selection)
            recomputeHeld()
            if let result { onResultChange?(result) }
        }
    }
    /// M26 P19: per-result and per-selection caches behind `selectedItems`, `items(in:)`, `state(ofGroup:)` and
    /// friends; rebuilt in the `didSet`s above and below, read by the screens (see ModuleFlowSelection.swift).
    private(set) var index = ResultIndex.empty
    private(set) var summary = SelectionSummary.empty
    /// What the selected items' pre-check says about moving them as they are: locked items, items this account or
    /// the helper can't move, macOS-protected items are held; the rest is movable. Folded so a folder and something
    /// inside it aren't counted twice. The headline figures use the movable part, so "ready to clean" is a number
    /// that can actually move; the confirm sheet lists held items with their reasons and remains the final word.
    struct SelectionReadiness: Equatable, Sendable {
        var movableCount = 0
        var movableSize: Int64 = 0
        var heldCount = 0
        var heldSize: Int64 = 0
    }
    private(set) var readiness = SelectionReadiness()
    var selectedMovableSize: Int64 { readiness.movableSize }
    var selectedMovableCount: Int { readiness.movableCount }
    /// Called whenever there's a new or changed result (a scan finished, or items moved to the Trash were
    /// dropped); not when Done clears it. AppModel uses it for the sidebar's badge.
    var onResultChange: (@MainActor (ModuleResult) -> Void)?
    /// Called only for a current scanner's final result, never for progress, restored data or cancelled work.
    var onScanCompleted: (@MainActor () -> Void)?
    var selection: Set<String> = [] {
        didSet {
            if let selectionConstraint {
                let allowed = selectionConstraint(oldValue, selection)
                if allowed != selection { selection = allowed }
            }
            summary = summary.updated(index: index, from: oldValue, to: selection) // O(changed), M26 P19
            recomputeHeld()
        }
    }
    /// Optional rule applied to every selection change: gets the old and the proposed selection and
    /// returns what's allowed (M3: never select every copy of a duplicate set).
    var selectionConstraint: (@MainActor (_ old: Set<String>, _ proposed: Set<String>) -> Set<String>)?
    /// Optional act-time check, run after confirmation and right before moving. Returns items that
    /// must stay, each with a reason; they're reported in the summary (M3: keep one copy of each set).
    var holdBack: (@MainActor (_ items: [ScanItem]) -> [(item: ScanItem, reason: String)])?
    var currentPath = ""
    var itemsVisited = 0
    var focusedGroupID: String?
    var focusedCategoryID: String?
    var sort: SortKey = .size
    var search = ""
    /// Items awaiting confirmation; non-nil shows the confirmation sheet.
    var pendingTrash: [ScanItem]?
    /// M18: the sheet's read-only pre-check of `pendingTrash`; nil while it runs.
    var pendingCheck: PendingCheck?
    /// M24: where the user is working, read for the confirm sheet (its Move button waits for `pendingCheck`, so
    /// this is set by then); `holdBack` reads it when Move is pressed. Cleared with the sheet.
    private(set) var pendingWork = WorkSignals()
    /// M24b: what processes have open, read with `pendingWork` and used the same way.
    private(set) var pendingOpen = OpenFileSet()
    /// M24: one token per `requestTrash`; the pre-check and the quit task act only on the request they started for
    /// (the same items asked for again after a Cancel is a new request).
    private var pendingToken = UUID()
    /// M18: "Quit and Move" is waiting for apps to close.
    var quittingOwners = false
    /// True when the user chose "Unlock and move" in the confirm sheet: lock flags this account may clear don't
    /// hold the selected items back.
    private(set) var pendingUnlock = false
    /// True when the user chose "Restore access and Move": owner write this account may restore doesn't hold items back.
    private(set) var pendingRestoreAccess = false
    var actDone = 0
    var actTotal = 0
    var actCurrent = ""
    var outcome: TrashOutcome?
    /// Selected vs moved vs left behind, and about what emptying the Bin gives back (for the summary screen).
    var receipt: CleanupReceipt?
    var undoOutcome: UndoOutcome?
    /// An Undo is running: the button is disabled and a second click does nothing (M22 D2).
    var undoing = false
    /// What the last move dropped from `result`; Undo lists what came back again, so the badge follows (M22).
    private var trashedItems: [ScanItem] = []

    private var progress: ScanProgress?
    private var scanTask: Task<Void, Never>?

    init(module: ModuleID, trash: TrashService, history: HistoryStore,
         scanner: @escaping @Sendable (ScanProgress) async -> ModuleResult) {
        self.module = module
        self.trash = trash
        self.history = history
        self.scanner = scanner
    }

    // MARK: Scanning

    func startScan() {
        progress?.cancel() // a scan still filling in a partial result stops here
        let progress = ScanProgress()
        self.progress = progress
        currentPath = ""
        itemsVisited = 0
        phase = .scanning
        let scanner = scanner
        scanTask = Task {
            let poller = Task { @MainActor in
                var shownVersion = 0
                while !Task.isCancelled {
                    self.currentPath = progress.currentPath
                    self.itemsVisited = progress.itemsVisited
                    if let partial = progress.partial, partial.version != shownVersion, self.progress === progress {
                        shownVersion = partial.version
                        self.showPartial(partial.result)
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            let result = await scanner(progress)
            poller.cancel()
            guard !result.wasCancelled, self.progress === progress else { return }
            if self.result?.isPartial == true, self.phase != .scanning {
                self.fill(from: result)
            } else {
                self.show(result)
            }
            if !result.isPartial { self.onScanCompleted?() }
        }
    }

    /// Stop was confirmed by the user: discard the partial scan and go back to the landing page.
    func stopScan() {
        progress?.cancel()
        progress = nil // a scan ending right now can't show its results after Stop (M22 D25)
        scanTask = nil
        phase = .landing
    }

    func show(_ result: ModuleResult) {
        self.result = result
        selection = Set(result.allItems.filter(\.selected).map(\.id))
        focusedGroupID = result.groups.first { group in result.categories(in: group).contains { !$0.items.isEmpty } }?.id
            ?? result.groups.first?.id
        focusedCategoryID = nil
        phase = .results
        Announce.scanned(result)
    }

    /// M18: slow categories still measuring. The first partial opens the results; later ones fill in.
    private func showPartial(_ partial: ModuleResult) {
        switch phase {
        case .scanning: show(partial)
        case .results, .review, .acting, .summary: fill(from: partial)
        case .landing: break
        }
    }

    /// Takes over only the categories that were still measuring; their recommended items join the selection.
    private func fill(from newer: ModuleResult) {
        guard let current = result, current.isPartial else { return }
        let before = index.ids
        let filled = current.filling(from: newer)
        result = filled
        selection.formUnion(filled.allItems.filter { $0.selected && !before.contains($0.id) }.map(\.id))
    }

    func startOver() {
        progress?.cancel()
        progress = nil // as in stopScan: an abandoned scan never shows up later
        result = nil
        selection = []
        outcome = nil
        undoOutcome = nil
        phase = .landing
    }

    // MARK: Review navigation

    func review(group: CategoryGroup? = nil) {
        if let group { focusedGroupID = group.id }
        focusedCategoryID = nil
        phase = .review
    }

    var focusedGroup: CategoryGroup? {
        result?.groups.first { $0.id == focusedGroupID } ?? result?.groups.first
    }

    var focusedCategory: CategoryResult? {
        guard let result, let group = focusedGroup else { return nil }
        let categories = result.categories(in: group)
        return categories.first { $0.id == focusedCategoryID }
            ?? categories.first { !$0.items.isEmpty } ?? categories.first
    }

    /// Items of a category after search and sort.
    func visibleItems(of category: CategoryResult) -> [ScanItem] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let filtered = query.isEmpty ? category.items : category.items.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.url.path.localizedCaseInsensitiveContains(query)
                || ($0.ownerName?.localizedCaseInsensitiveContains(query) ?? false)
        }
        switch sort {
        case .size: return filtered.sorted { $0.allocatedSize > $1.allocatedSize }
        case .name: return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .date: return filtered.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
    }

    /// Removes items from the current result (moved to the Trash, or an ignore rule was added); returns them.
    @discardableResult
    func drop(where predicate: (ScanItem) -> Bool) -> [ScanItem] {
        guard var result else { return [] }
        var dropped: [ScanItem] = []
        for index in result.categories.indices {
            dropped += result.categories[index].items.filter(predicate)
            result.categories[index].items.removeAll(where: predicate)
        }
        selection.subtract(dropped.map(\.id)) // once, not per category: each write rebuilds the summary (M26 P19)
        self.result = result
        return dropped
    }

    // MARK: Acting

    struct PendingCheck {
        /// Items with a known blocker. They are excluded from the confirmed move and reported in the summary.
        var blocked: [(item: ScanItem, block: TrashBlock)]
        /// Apps that are open now and own some of the items (held back unless they quit first).
        var openApps: [(bundleID: String, name: String)]
        /// Bytes that may stay on disk after the Trash is emptied (clones, other hard links).
        var sharedBytes: Int64
        /// M24: items in a project being worked on right now, or (M24b) that a process has open (held back unless
        /// that stops).
        var working: [(item: ScanItem, reason: String)] = []
    }

    /// Refreshes `readiness`: folds the selected items the way a move does, then splits them into what the
    /// read-only pre-check says will move and what stays (with the reason shown in the confirm sheet).
    private func recomputeHeld() {
        guard !selection.isEmpty else { readiness = SelectionReadiness(); return }
        var next = SelectionReadiness()
        for item in ScanItemFolding.outermost(selectedItems) {
            if trash.blocker(for: item.url, within: item.allowedRoot, module: module) == nil {
                next.movableCount += 1
                next.movableSize += item.allocatedSize
            } else {
                next.heldCount += 1
                next.heldSize += item.allocatedSize
            }
        }
        readiness = next
    }

    func requestTrash(_ items: [ScanItem], unlockLocked: Bool = false, restoringAccess: Bool = false) {
        let actionable = items.filter(\.canTrash)
        guard !actionable.isEmpty else { return }
        pendingTrash = actionable
        pendingUnlock = unlockLocked
        pendingRestoreAccess = restoringAccess
        pendingCheck = nil
        pendingWork = WorkSignals()
        pendingOpen = OpenFileSet()
        let token = UUID()
        pendingToken = token
        let openApps = CleanupScanSetup.openAppsNow()
        let trash = trash
        let module = module
        Task {
            async let work = CleanupScanSetup.workNow(roots: trash.pathGuard.roots)
            async let open = CleanupScanSetup.openFilesNow() // M24b
            let blocked = await runBlocking {
                ScanItemFolding.outermost(actionable).compactMap { item in
                    trash.blocker(for: item.url, within: item.allowedRoot, module: module,
                                  unlockingLocked: unlockLocked, restoringAccess: restoringAccess,
                                  checkDescendants: true).map { (item: item, block: $0) }
                }
            }
            let (signals, openFiles) = await (work, open)
            guard self.pendingToken == token else { return } // cancelled or replaced meanwhile
            self.pendingWork = signals
            self.pendingOpen = openFiles
            // Owner apps have their own list (and "Quit and Move"), so they're not part of `working`.
            self.pendingCheck = PendingCheck(blocked: blocked, openApps: OpenOwners.apps(of: actionable, openApps: openApps),
                                             sharedBytes: actionable.reduce(0) { $0 + $1.sharedSize },
                                             working: InUse.heldBack(actionable, openApps: [], work: signals, open: openFiles))
        }
    }

    func cancelTrash() {
        pendingTrash = nil
        pendingUnlock = false
        pendingRestoreAccess = false
        pendingCheck = nil
        pendingWork = WorkSignals()
        pendingOpen = OpenFileSet()
        pendingToken = UUID()
    }

    /// M18 "Quit and Move": asks the open owner apps to quit, waits for them, then moves. Whatever is still open then
    /// is held back (`holdBack`) and reported. After the quit, open files are read again so an item that is no longer
    /// in use can move on this same confirmation.
    func quitOwnersThenConfirm() {
        guard let apps = pendingCheck?.openApps, !apps.isEmpty else { return confirmTrash() }
        quittingOwners = true
        let token = pendingToken
        Task {
            _ = await AppQuitter.quit(bundleIDs: apps.map(\.bundleID))
            quittingOwners = false
            guard pendingToken == token else { return } // cancelled (or replaced) while apps quit
            confirmTrash()
        }
    }

    /// The sheet's Move waits for `pendingCheck` (and so for `pendingWork`); the development autopilots call this
    /// straight after `requestTrash`, where a fixture root never matches a real workplace anyway.
    func confirmTrash() {
        guard let confirmed = pendingTrash else { return }
        let preflightBlocked = pendingCheck?.blocked ?? []
        let blockedIDs = Set(preflightBlocked.map(\.item.id))
        pendingTrash = nil
        pendingCheck = nil
        let unlockLocked = pendingUnlock
        pendingUnlock = false
        let restoreAccess = pendingRestoreAccess
        pendingRestoreAccess = false
        actDone = 0
        actTotal = confirmed.count
        actCurrent = "Checking what's open…"
        phase = .acting
        // The scan's start is the earliest any size could have been measured, so the reuse window errs towards measuring again.
        let measuredAt = result?.startedAt
        let trash = trash
        let module = module
        let roots = trash.pathGuard.roots
        Task {
            // M24b review: the work and open-file signals are read again now, right before moving, not when the sheet
            // opened (it can sit open for minutes); the act-time read gets a longer timeout than the sheet's.
            async let work = CleanupScanSetup.workNow(roots: roots)
            async let open = CleanupScanSetup.openFilesNow(timeout: CleanupScanSetup.actTimeout)
            let (signals, openFiles) = await (work, open)
            pendingWork = signals
            pendingOpen = openFiles
            let held = holdBack?(confirmed) ?? []
            let heldIDs = Set(held.map(\.item.id)).union(blockedIDs)
            // Fold before filtering: a child of a selected but blocked parent must not move separately.
            let items = ScanItemFolding.outermost(confirmed).filter { !heldIDs.contains($0.id) }
            let heldFailures = preflightBlocked.map {
                TrashFailure(path: $0.item.url.path, reason: $0.block.reason, block: $0.block)
            } + held.filter { !blockedIDs.contains($0.item.id) }.map {
                TrashFailure(path: $0.item.url.path, reason: $0.reason)
            }
            actTotal = items.count
            actCurrent = ""
            let requests = items.map {
                TrashRequest(url: $0.url, allowedRoot: $0.allowedRoot, knownBytes: $0.allocatedSize, measuredAt: measuredAt)
            }
            let outcome = await Task.detached {
                trash.moveToTrash(requests, module: module, unlockLocked: unlockLocked, restoreAccess: restoreAccess) { done, total, current in
                    Task { @MainActor in
                        self.actDone = done
                        self.actTotal = total
                        self.actCurrent = current
                    }
                }
            }.value
            history.append(HistoryEntry(module: module, action: "Moved to Trash",
                                        count: outcome.moved.count, bytes: outcome.bytesFreed, batch: outcome.batch))
            if !outcome.moved.isEmpty { FeedbackSound.play(.movedToTrash) }
            let movedPaths = Set(outcome.moved.map(\.original))
            trashedItems = drop { Self.isListed($0, in: movedPaths) }
            self.outcome = TrashOutcome(batch: outcome.batch, moved: outcome.moved,
                                        failures: heldFailures + outcome.failures,
                                        persistenceWarning: outcome.persistenceWarning)
            receipt = CleanupReceipt(selected: confirmed.map(CleanupReceipt.Line.init), outcome: self.outcome ?? outcome)
            undoOutcome = nil
            phase = .summary
            Announce.moved(outcome)
        }
    }

    func undo() {
        guard let outcome, !undoing else { return }
        undoing = true
        let trash = trash
        Task {
            let undo = await Task.detached { trash.undo(batch: outcome.batch) }.value
            history.append(HistoryEntry(module: module, action: "Put back from Trash",
                                        count: undo.restored.count, bytes: undo.restored.reduce(0) { $0 + $1.bytes },
                                        restoredBatch: outcome.batch))
            if !undo.restored.isEmpty { FeedbackSound.play(.putBack) }
            relist(trashedItems.filter { Self.isListed($0, in: Set(undo.restored.map(\.original))) })
            undoOutcome = undo
            undoing = false
            Announce.putBack(undo)
        }
    }

    /// An item is (or sits inside) one of `paths`, as the ledger records them.
    private static func isListed(_ item: ScanItem, in paths: Set<String>) -> Bool {
        paths.contains(item.url.path) || paths.contains(PathUtils.location(item.url.path) ?? "")
    }

    /// Puts items that came back from the Trash into their categories again.
    private func relist(_ items: [ScanItem]) {
        guard var result, !items.isEmpty else { return }
        for item in items {
            guard let index = result.categories.firstIndex(where: { $0.id == item.category }) else { continue }
            result.categories[index].items.append(item)
        }
        self.result = result
    }

    var ledgerError: String? { trash.ledger.lastError }
}
