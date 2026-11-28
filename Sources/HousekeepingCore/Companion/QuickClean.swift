import Foundation

/// What the menu-bar Clean button may move: Cleanup items that are `safe`, preselected and movable.
/// Everything else (review items, list-only categories) stays for the full Cleanup review.
public struct QuickCleanPlan: Sendable, Equatable {
    public struct Category: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let symbol: String
        public let bytes: Int64
        public let count: Int
    }

    public let items: [ScanItem]
    /// Categories with eligible items, largest first.
    public let categories: [Category]
    /// Some places couldn't be read (Full Disk Access or administrator); there may be more junk.
    public let needsAccess: Bool
    /// When the scan behind the plan started: its sizes are reused for the move only while fresh.
    public let measuredAt: Date

    public static func isEligible(_ item: ScanItem) -> Bool { item.risk == .safe && item.selected && item.canTrash }

    public init(result: ModuleResult) {
        var seen = Set<String>()
        var items: [ScanItem] = []
        var categories: [Category] = []
        for category in result.categories {
            let picked = category.items.filter { Self.isEligible($0) && seen.insert($0.id).inserted }
            guard !picked.isEmpty else { continue }
            items += picked
            categories.append(Category(id: category.id, title: category.info.title, symbol: category.info.symbol,
                                       bytes: picked.reduce(0) { $0 + $1.allocatedSize }, count: picked.count))
        }
        self.items = items
        self.categories = categories.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.title < $1.title }
        needsAccess = result.categories.contains { $0.needsPermission != nil }
        measuredAt = result.startedAt
    }

    public var count: Int { items.count }
    public var bytes: Int64 { items.reduce(0) { $0 + $1.allocatedSize } }
    public var isEmpty: Bool { items.isEmpty }
    public func top(_ limit: Int) -> [Category] { Array(categories.prefix(max(0, limit))) }
}

/// A plan the user confirmed in the window. Only `QuickClean.confirm()` can make one, so nothing can be
/// moved without passing through the confirmation step.
public struct ConfirmedQuickClean: Sendable, Equatable {
    public let plan: QuickCleanPlan
    fileprivate init(plan: QuickCleanPlan) { self.plan = plan }
}

/// What a clean did, for the result view and Undo.
public struct QuickCleanReceipt: Sendable, Equatable {
    public let batch: UUID
    public let moved: Int
    public let bytes: Int64
    public let failures: [String]

    public init(_ outcome: TrashOutcome) {
        batch = outcome.batch
        moved = outcome.moved.count
        bytes = outcome.bytesFreed
        failures = outcome.failures.map { "\(($0.path as NSString).lastPathComponent): \($0.reason)" }
    }
}

/// The menu-bar clean, step by step: scan → found → confirm (in the window) → clean → cleaned → Undo.
public struct QuickClean: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case scanning
        case found(QuickCleanPlan)
        case confirming(QuickCleanPlan)
        case cleaning(QuickCleanPlan)
        case cleaned(QuickCleanReceipt)
        case undoing(QuickCleanReceipt)
        case restored(QuickCleanReceipt, restored: Int, failures: [String])
    }

    public private(set) var phase: Phase = .idle

    public init() {}

    public var isBusy: Bool {
        switch phase {
        case .scanning, .cleaning, .undoing: true
        default: false
        }
    }

    /// Starts a scan unless one is running or a move is in flight or awaiting confirmation.
    @discardableResult
    public mutating func startScan() -> Bool {
        switch phase {
        case .idle, .found, .cleaned, .restored:
            phase = .scanning
            return true
        case .scanning, .confirming, .cleaning, .undoing:
            return false
        }
    }

    public mutating func finishScan(_ result: ModuleResult) {
        guard phase == .scanning else { return }
        phase = result.wasCancelled ? .idle : .found(QuickCleanPlan(result: result))
    }

    public mutating func cancelScan() {
        if phase == .scanning { phase = .idle }
    }

    /// Shows the confirmation step. Needs a non-empty plan.
    @discardableResult
    public mutating func requestConfirmation() -> Bool {
        guard case .found(let plan) = phase, !plan.isEmpty else { return false }
        phase = .confirming(plan)
        return true
    }

    public mutating func cancelConfirmation() {
        if case .confirming(let plan) = phase { phase = .found(plan) }
    }

    /// The user confirmed: returns the only token `QuickCleanAction.perform` accepts. Nil from any other step.
    public mutating func confirm() -> ConfirmedQuickClean? {
        guard case .confirming(let plan) = phase else { return nil }
        phase = .cleaning(plan)
        return ConfirmedQuickClean(plan: plan)
    }

    public mutating func finishCleaning(_ outcome: TrashOutcome) {
        guard case .cleaning = phase else { return }
        phase = .cleaned(QuickCleanReceipt(outcome))
    }

    /// Starts Undo of the last clean; returns its batch.
    public mutating func startUndo() -> QuickCleanReceipt? {
        guard case .cleaned(let receipt) = phase, receipt.moved > 0 else { return nil }
        phase = .undoing(receipt)
        return receipt
    }

    public mutating func finishUndo(_ outcome: UndoOutcome) {
        guard case .undoing(let receipt) = phase else { return }
        phase = .restored(receipt, restored: outcome.restored.count,
                          failures: outcome.failures.map { "\(($0.path as NSString).lastPathComponent): \($0.reason)" })
    }

    /// Back to the start (Done / close). Not while work is running.
    public mutating func reset() {
        if !isBusy { phase = .idle }
    }
}

/// The moving part of the trash service, so tests can stub it. Production uses `TrashService`.
public protocol CompanionTrashing: Sendable {
    func moveBatchToTrash(_ requests: [TrashRequest], module: ModuleID) -> TrashOutcome
    func undoBatch(_ batch: UUID) -> UndoOutcome
}

extension TrashService: CompanionTrashing {
    public func moveBatchToTrash(_ requests: [TrashRequest], module: ModuleID) -> TrashOutcome {
        moveToTrash(requests, module: module, progress: nil)
    }

    public func undoBatch(_ batch: UUID) -> UndoOutcome { undo(batch: batch) }
}

/// Moves a confirmed clean to the Trash and records it in History, like Cleanup does.
public enum QuickCleanAction {
    public static let module = ModuleID.cleanup

    /// Only `safe && selected && canTrash` items, as `.cleanup`, in one batch (Undo puts the batch back).
    /// M18: caches whose app is open now (`openApps`, read right before moving) are held back and reported.
    /// M24: so is anything in a project being worked on (`work`, read right before moving too).
    /// M24b: and anything a process has open (`open`, likewise); `InUse` keeps the three in one order.
    public static func perform(_ confirmed: ConfirmedQuickClean, trash: some CompanionTrashing,
                               history: HistoryStore, openApps: Set<String> = [],
                               work: WorkSignals = WorkSignals(), open: OpenFileSet = OpenFileSet()) -> TrashOutcome {
        let eligible = confirmed.plan.items.filter(QuickCleanPlan.isEligible)
        let held = InUse.heldBack(eligible, openApps: openApps, work: work, open: open)
        let heldIDs = Set(held.map(\.item.id))
        let requests = eligible.filter { !heldIDs.contains($0.id) }
            .map { TrashRequest(url: $0.url, allowedRoot: $0.allowedRoot, knownBytes: $0.allocatedSize,
                                measuredAt: confirmed.plan.measuredAt) }
        let moved = trash.moveBatchToTrash(requests, module: module)
        let outcome = TrashOutcome(batch: moved.batch, moved: moved.moved,
                                   failures: held.map { TrashFailure(path: $0.item.url.path, reason: $0.reason) } + moved.failures)
        history.append(HistoryEntry(module: module, action: "Moved to Trash", count: outcome.moved.count,
                                    bytes: outcome.bytesFreed, batch: outcome.batch))
        coreLog.notice("menu-bar clean: moved \(outcome.moved.count) items, \(outcome.failures.count) failed")
        return outcome
    }

    public static func undo(_ receipt: QuickCleanReceipt, trash: some CompanionTrashing, history: HistoryStore) -> UndoOutcome {
        let outcome = trash.undoBatch(receipt.batch)
        history.append(HistoryEntry(module: module, action: "Put back from Trash", count: outcome.restored.count,
                                    bytes: outcome.restored.reduce(0) { $0 + $1.bytes }, restoredBatch: receipt.batch))
        return outcome
    }
}
