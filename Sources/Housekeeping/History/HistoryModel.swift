import HousekeepingCore
import SwiftUI

/// State of the History screen: a snapshot of the history store and the Trash ledger, the filter,
/// and Put Back. Re-read on appear, when the app becomes active and after every Put Back.
@MainActor @Observable
final class HistoryModel {
    enum Filter: Hashable {
        case all
        /// Moves that can still be put back.
        case inTrash
        case module(ModuleID)
    }

    /// A Put Back waiting for confirmation (non-nil shows the sheet).
    struct PendingPutBack: Identifiable {
        let entry: HistoryEntry
        let items: [LedgerEntry]
        var id: UUID { entry.id }
        var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    }

    /// What the last Put Back did, shown as a banner above the timeline.
    struct PutBackReport: Identifiable {
        let id = UUID()
        let module: ModuleID
        let restored: [LedgerEntry]
        let failures: [TrashFailure]
        var bytes: Int64 { restored.reduce(0) { $0 + $1.bytes } }
    }

    private let trash: TrashService
    private let history: HistoryStore

    private(set) var entries: [HistoryEntry] = []
    private(set) var states: [UUID: PutBackState] = [:]
    /// Computed once per refresh (they don't depend on the filter or search).
    private(set) var modules: [ModuleID] = []
    private var periodTotals: [HistoryPeriod: HistoryTotals] = [:]
    private var counts: [Filter: Int] = [:]
    /// "Now" of the last refresh, so all totals agree with each other.
    private(set) var now = Date()
    var filter: Filter = .all
    var search = ""
    var pendingPutBack: PendingPutBack?
    private(set) var workingEntry: UUID?
    var report: PutBackReport?

    init(trash: TrashService, history: HistoryStore) {
        self.trash = trash
        self.history = history
    }

    func refresh() {
        now = Date()
        entries = history.all
        states = HistoryPutBack.states(for: entries, ledger: trash.ledger.all, history: entries)
        modules = HistoryTimeline.modules(in: entries)
        periodTotals = Dictionary(uniqueKeysWithValues: HistoryPeriod.allCases.map { ($0, HistoryTotals(entries, in: $0, now: now)) })
        var counts: [Filter: Int] = [.all: entries.count, .inTrash: 0]
        for entry in entries {
            counts[.module(entry.module), default: 0] += 1
            if states[entry.id]?.canPutBack == true { counts[.inTrash, default: 0] += 1 }
        }
        self.counts = counts
        if case .module(let module) = filter, !modules.contains(module) { filter = .all }
    }

    // MARK: Derived

    var isEmpty: Bool { entries.isEmpty }
    func totals(_ period: HistoryPeriod) -> HistoryTotals { periodTotals[period] ?? HistoryTotals() }
    func state(_ entry: HistoryEntry) -> PutBackState { states[entry.id] ?? .notApplicable }

    var visibleEntries: [HistoryEntry] {
        let module: ModuleID? = if case .module(let id) = filter { id } else { nil }
        let matching = HistoryTimeline.filter(entries, module: module, search: search) { ModuleStyle.of($0).title }
        return filter == .inTrash ? matching.filter { state($0).canPutBack } : matching
    }

    var days: [HistoryDay] { HistoryTimeline.days(visibleEntries) }

    func count(_ filter: Filter) -> Int { counts[filter] ?? 0 }

    // MARK: Put Back

    /// Re-checks the Trash first, so the sheet lists exactly what can still come back.
    func requestPutBack(_ entry: HistoryEntry) {
        refresh()
        guard let batch = entry.batch, state(entry).canPutBack else { return }
        let items = HistoryPutBack.itemsInTrash(batch: batch, ledger: trash.ledger.all)
        guard !items.isEmpty else { return }
        pendingPutBack = PendingPutBack(entry: entry, items: items)
    }

    func confirmPutBack() {
        guard let pending = pendingPutBack else { return }
        pendingPutBack = nil
        workingEntry = pending.entry.id
        let trash = trash
        let history = history
        let entry = pending.entry
        Task {
            let undo = await Task.detached { HistoryPutBack.putBack(entry, trash: trash, history: history) }.value
            workingEntry = nil
            if let undo {
                report = PutBackReport(module: entry.module, restored: undo.restored, failures: undo.failures)
                Announce.putBack(undo)
                if !undo.restored.isEmpty { FeedbackSound.play(.putBack) }
            }
            refresh()
        }
    }
}
