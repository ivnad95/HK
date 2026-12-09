import Foundation

/// What a history line did. Moves count towards "Moved X to the Trash"; put-backs and other
/// actions (maintenance, revoking a permission, …) are listed but counted separately.
public enum HistoryKind: Sendable, Equatable {
    case movedToTrash, putBack, other
}

extension HistoryEntry {
    /// The action title every put-back records.
    public static let putBackAction = "Put back from Trash"

    public var kind: HistoryKind {
        if restoredBatch != nil || action.hasPrefix("Put back") { return .putBack }
        if batch != nil || Self.isLegacyMove(action) { return .movedToTrash }
        return .other
    }

    /// Entries written before `batch` existed: the titles the modules used for moves to the Trash.
    private static func isLegacyMove(_ action: String) -> Bool {
        action.hasSuffix("to Trash") || action.hasPrefix("Uninstalled ") || action == "Removed launch item"
    }
}

/// One day of history, newest entry first.
public struct HistoryDay: Sendable, Identifiable, Equatable {
    /// Start of the day in the calendar used for grouping.
    public let day: Date
    public let entries: [HistoryEntry]
    public var id: Date { day }

    /// Bytes moved to the Trash that day (put-backs and other actions don't count).
    public var bytesMoved: Int64 {
        entries.filter { $0.kind == .movedToTrash }.reduce(0) { $0 + $1.bytes }
    }
}

/// The period a total covers. Weeks and months follow the calendar (locale's first weekday).
public enum HistoryPeriod: String, Sendable, CaseIterable {
    case today, week, month, allTime

    /// nil for all time.
    public func interval(containing now: Date, calendar: Calendar = .current) -> DateInterval? {
        switch self {
        case .today: calendar.dateInterval(of: .day, for: now)
        case .week: calendar.dateInterval(of: .weekOfYear, for: now)
        case .month: calendar.dateInterval(of: .month, for: now)
        case .allTime: nil
        }
    }
}

/// Totals over a set of history entries.
public struct HistoryTotals: Sendable, Equatable {
    public var actions = 0
    public var itemsMoved = 0
    public var bytesMoved: Int64 = 0
    public var itemsPutBack = 0
    public var bytesPutBack: Int64 = 0
    /// Bytes moved to the Trash, per module.
    public var bytesMovedByModule: [ModuleID: Int64] = [:]

    public init() {}

    public init(_ entries: [HistoryEntry]) {
        for entry in entries {
            actions += 1
            switch entry.kind {
            case .movedToTrash:
                itemsMoved += entry.count
                bytesMoved += entry.bytes
                bytesMovedByModule[entry.module, default: 0] += entry.bytes
            case .putBack:
                itemsPutBack += entry.count
                bytesPutBack += entry.bytes
            case .other:
                break
            }
        }
    }

    public init(_ entries: [HistoryEntry], in period: HistoryPeriod, now: Date = Date(), calendar: Calendar = .current) {
        guard let interval = period.interval(containing: now, calendar: calendar) else {
            self.init(entries)
            return
        }
        // Half-open: an entry exactly at the end belongs to the next period.
        self.init(entries.filter { $0.date >= interval.start && $0.date < interval.end })
    }

    /// Modules that moved something, largest first (ties in sidebar order).
    public var modulesByBytes: [(module: ModuleID, bytes: Int64)] {
        bytesMovedByModule
            .filter { $0.value > 0 }
            .map { (module: $0.key, bytes: $0.value) }
            .sorted { lhs, rhs in
                lhs.bytes != rhs.bytes ? lhs.bytes > rhs.bytes
                    : (ModuleID.allCases.firstIndex(of: lhs.module) ?? 0) < (ModuleID.allCases.firstIndex(of: rhs.module) ?? 0)
            }
    }
}

public enum HistoryTimeline {
    /// Groups entries by calendar day: newest day first, newest entry first within a day.
    public static func days(_ entries: [HistoryEntry], calendar: Calendar = .current) -> [HistoryDay] {
        // The store's order breaks ties between equal dates: the later-appended entry comes first.
        let indexed = entries.enumerated().map { (order: $0.offset, entry: $0.element) }
        let grouped = Dictionary(grouping: indexed) { calendar.startOfDay(for: $0.entry.date) }
        return grouped
            .map { day, items in
                HistoryDay(day: day, entries: items.sorted { ($0.entry.date, $0.order) > ($1.entry.date, $1.order) }.map(\.entry))
            }
            .sorted { $0.day > $1.day }
    }

    /// Entries of one module (nil = all) whose action or module title contains `search`.
    public static func filter(_ entries: [HistoryEntry], module: ModuleID?, search: String,
                              moduleTitle: (ModuleID) -> String = { $0.rawValue }) -> [HistoryEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { entry in
            if let module, entry.module != module { return false }
            guard !query.isEmpty else { return true }
            return entry.action.localizedCaseInsensitiveContains(query) || entry.displayAction.localizedCaseInsensitiveContains(query)
                || moduleTitle(entry.module).localizedCaseInsensitiveContains(query)
        }
    }

    /// Modules that appear in the history, in sidebar order.
    public static func modules(in entries: [HistoryEntry]) -> [ModuleID] {
        let present = Set(entries.map(\.module))
        return ModuleID.allCases.filter(present.contains)
    }
}
