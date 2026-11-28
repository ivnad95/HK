import Foundation
import Testing
@testable import HousekeepingCore

/// Opt-in, read-only: `HK_REAL_SCAN=1 swift test --filter HistoryRealMac`.
/// Reads the real history and Undo ledger as plain bytes (never through `HistoryStore` /
/// `TrashLedger`, which move a corrupt file aside), and times a History refresh at scale.
@Suite("HistoryRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct HistoryRealMacTests {
    static func decode<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = FileManager.default.contents(atPath: url.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    @Test func realHistoryStates() {
        let data = Roots.system.appData
        let entries = Self.decode([HistoryEntry].self, data.appendingPathComponent("history.json")) ?? []
        let ledger = Self.decode([LedgerEntry].self, data.appendingPathComponent("trash-ledger.json")) ?? []
        let clock = ContinuousClock()
        var states: [UUID: PutBackState] = [:]
        var days: [HistoryDay] = []
        let elapsed = clock.measure {
            states = HistoryPutBack.states(for: entries, ledger: ledger, history: entries)
            days = HistoryTimeline.days(entries)
            _ = HistoryTotals(entries, in: .month)
        }
        let available = states.values.filter(\.canPutBack).count
        print("HISTORY real: \(entries.count) entries, \(ledger.count) ledger items, \(days.count) days, "
              + "\(available) can be put back, refresh \(elapsed)")
    }

    /// Ten thousand actions (years of daily use) with a ledger of 2,000 items, half still in the Trash.
    @Test func refreshAtScale() {
        let now = Date()
        var entries: [HistoryEntry] = []
        var ledger: [LedgerEntry] = []
        for index in 0..<10_000 {
            let date = now.addingTimeInterval(-Double(index) * 3_600)
            let module = ModuleID.allCases[index % ModuleID.allCases.count]
            let batch = UUID()
            entries.append(HistoryEntry(date: date, module: module, action: "Moved to Trash", count: 2, bytes: 4_096, batch: batch))
            if index < 1_000 {
                for item in 0..<2 {
                    ledger.append(LedgerEntry(id: UUID(), batch: batch, date: date, module: module, original: "/x/\(index)/\(item)",
                                              trashed: "/nonexistent-\(index)-\(item)", allowedRoot: "/x", bytes: 2_048))
                }
            }
        }
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            let states = HistoryPutBack.states(for: entries, ledger: ledger, history: entries) { $0.hasSuffix("-0") }
            _ = HistoryTimeline.days(entries)
            for period in HistoryPeriod.allCases { _ = HistoryTotals(entries, in: period, now: now) }
            #expect(states.values.filter(\.canPutBack).count == 1_000)
        }
        print("HISTORY 10k entries + 2k ledger items: refresh \(elapsed)")
    }
}
