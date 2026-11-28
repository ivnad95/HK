import Foundation

/// Whether a history line's items can still be put back from the Trash.
public enum PutBackState: Sendable, Equatable {
    /// Not a move to the Trash, nothing was moved, or an old entry with no ledger batch.
    case notApplicable
    /// Some or all of the batch is still in the Trash, with Housekeeper's ledger entry.
    case available(items: Int, bytes: Int64)
    /// A later action put the batch back (`partial`: only some of it; the rest is gone).
    case putBack(partial: Bool)
    /// None of it is in the Trash any more (emptied, or moved out by hand).
    case emptied

    public var canPutBack: Bool {
        if case .available = self { return true }
        return false
    }
}

/// Put Back from History. Reads the ledger only; the move itself goes through `TrashService.undo`,
/// which never overwrites and never creates folders.
public enum HistoryPutBack {
    public typealias Exists = @Sendable (String) -> Bool
    public static let inTrashNow: Exists = { PathUtils.lstatError($0) == 0 }

    /// Ledger entries of `batch` whose trashed copy is still there.
    public static func itemsInTrash(batch: UUID, ledger: [LedgerEntry], exists: Exists = inTrashNow) -> [LedgerEntry] {
        ledger.filter { $0.batch == batch && exists($0.trashed) }
    }

    public static func state(of entry: HistoryEntry, ledger: [LedgerEntry], history: [HistoryEntry],
                             exists: Exists = inTrashNow) -> PutBackState {
        states(for: [entry], ledger: ledger, history: history, exists: exists)[entry.id] ?? .notApplicable
    }

    public static func canPutBack(_ entry: HistoryEntry, ledger: [LedgerEntry], exists: Exists = inTrashNow) -> Bool {
        state(of: entry, ledger: ledger, history: [], exists: exists).canPutBack
    }

    /// States for many entries at once (one pass over the ledger and the history).
    public static func states(for entries: [HistoryEntry], ledger: [LedgerEntry], history: [HistoryEntry],
                              exists: Exists = inTrashNow) -> [UUID: PutBackState] {
        var inTrash: [UUID: (items: Int, bytes: Int64)] = [:]
        for item in ledger where exists(item.trashed) {
            inTrash[item.batch, default: (0, 0)].items += 1
            inTrash[item.batch, default: (0, 0)].bytes += item.bytes
        }
        var restored: [UUID: Int] = [:]
        for entry in history {
            if let batch = entry.restoredBatch { restored[batch, default: 0] += entry.count }
        }
        var result: [UUID: PutBackState] = [:]
        for entry in entries {
            guard entry.kind == .movedToTrash, entry.count > 0, let batch = entry.batch else {
                result[entry.id] = .notApplicable
                continue
            }
            if let still = inTrash[batch] {
                result[entry.id] = .available(items: still.items, bytes: still.bytes)
            } else if let count = restored[batch], count > 0 {
                result[entry.id] = .putBack(partial: count < entry.count)
            } else {
                result[entry.id] = .emptied
            }
        }
        return result
    }

    /// Puts back what's still in the Trash from `entry`'s batch and records a "Put back from Trash"
    /// line (linked through `restoredBatch`) when anything came back. Returns nil when `entry`
    /// isn't a move with a batch. Blocking: call it off the main thread.
    public static func putBack(_ entry: HistoryEntry, trash: TrashService, history: HistoryStore,
                               now: Date = Date()) -> UndoOutcome? {
        guard entry.kind == .movedToTrash, let batch = entry.batch else { return nil }
        let undo = trash.undo(batch: batch)
        if !undo.restored.isEmpty {
            history.append(HistoryEntry(date: now, module: entry.module, action: HistoryEntry.putBackAction,
                                        count: undo.restored.count, bytes: undo.restored.reduce(0) { $0 + $1.bytes },
                                        restoredBatch: batch))
        }
        return undo
    }
}
