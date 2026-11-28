import Foundation
import Testing
@testable import HousekeepingCore

/// Grouping, totals, filters and decoding of the action history. Pure: no file system except
/// the store-decoding test, which works in a temp fixture.
@Suite("History timeline")
struct HistoryTimelineTests {
    /// Gregorian, UTC, weeks start on Monday: results don't depend on the test Mac's locale.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    static func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    static func move(_ iso: String, _ module: ModuleID, count: Int = 1, bytes: Int64) -> HistoryEntry {
        HistoryEntry(date: at(iso), module: module, action: "Moved to Trash", count: count, bytes: bytes, batch: UUID())
    }

    /// Sunday 18 October 2026, noon UTC.
    static let now = at("2026-10-18T12:00:00Z")

    static let sample: [HistoryEntry] = [
        move("2026-09-30T23:59:59Z", .cleanup, count: 40, bytes: 800),                 // last month
        move("2026-10-10T08:00:00Z", .myClutter, count: 3, bytes: 400),                // this month, last week
        HistoryEntry(date: at("2026-10-15T09:00:00Z"), module: .performance, action: "Flush DNS cache", count: 1, bytes: 0),
        move("2026-10-17T10:00:00Z", .spaceLens, count: 2, bytes: 200),
        HistoryEntry(date: at("2026-10-17T10:05:00Z"), module: .spaceLens, action: HistoryEntry.putBackAction,
                     count: 1, bytes: 50, restoredBatch: UUID()),
        move("2026-10-18T09:30:00Z", .cleanup, count: 13, bytes: 100),
        move("2026-11-01T00:00:00Z", .cleanup, count: 1, bytes: 5),                    // next month (boundary)
    ]

    @Test func groupsByDayNewestFirst() {
        let days = HistoryTimeline.days(Self.sample, calendar: Self.calendar)
        #expect(days.map(\.day) == ["2026-11-01", "2026-10-18", "2026-10-17", "2026-10-15", "2026-10-10", "2026-09-30"]
            .map { Self.at($0 + "T00:00:00Z") })
        let seventeenth = days[2]
        #expect(seventeenth.entries.map(\.action) == [HistoryEntry.putBackAction, "Moved to Trash"])
        #expect(seventeenth.bytesMoved == 200, "put-backs don't count as moved")
        #expect(days[3].bytesMoved == 0, "other actions don't count as moved")
        #expect(days.flatMap(\.entries).count == Self.sample.count)
    }

    @Test func equalDatesKeepTheLaterAppendedFirst() {
        let date = Self.at("2026-10-18T09:00:00Z")
        let first = HistoryEntry(date: date, module: .cleanup, action: "Moved to Trash", count: 1, bytes: 1, batch: UUID())
        let second = HistoryEntry(date: date, module: .cleanup, action: HistoryEntry.putBackAction, count: 1, bytes: 1,
                                  restoredBatch: first.batch)
        let day = HistoryTimeline.days([first, second], calendar: Self.calendar)
        #expect(day.first?.entries.map(\.id) == [second.id, first.id])
    }

    @Test func emptyHistoryHasNoDaysAndZeroTotals() {
        #expect(HistoryTimeline.days([], calendar: Self.calendar).isEmpty)
        #expect(HistoryTotals([], in: .month, now: Self.now, calendar: Self.calendar) == HistoryTotals())
        #expect(HistoryTimeline.modules(in: []).isEmpty)
    }

    @Test func totalsPerPeriod() {
        let week = HistoryTotals(Self.sample, in: .week, now: Self.now, calendar: Self.calendar)
        #expect(week.actions == 4)          // 15th, 17th ×2, 18th
        #expect(week.bytesMoved == 300)
        #expect(week.itemsMoved == 15)
        #expect(week.bytesPutBack == 50 && week.itemsPutBack == 1)

        let month = HistoryTotals(Self.sample, in: .month, now: Self.now, calendar: Self.calendar)
        #expect(month.actions == 5)
        #expect(month.bytesMoved == 700, "30 Sep 23:59:59 and 1 Nov 00:00 are outside October")

        let today = HistoryTotals(Self.sample, in: .today, now: Self.now, calendar: Self.calendar)
        #expect(today.actions == 1 && today.bytesMoved == 100)

        let all = HistoryTotals(Self.sample, in: .allTime, now: Self.now, calendar: Self.calendar)
        #expect(all.actions == Self.sample.count)
        #expect(all.bytesMoved == 1_505)
    }

    @Test func totalsPerModule() {
        let month = HistoryTotals(Self.sample, in: .month, now: Self.now, calendar: Self.calendar)
        #expect(month.bytesMovedByModule == [.myClutter: 400, .spaceLens: 200, .cleanup: 100])
        #expect(month.modulesByBytes.map(\.module) == [.myClutter, .spaceLens, .cleanup])
        #expect(month.bytesMovedByModule[.performance] == nil, "maintenance moves nothing")

        // Ties follow sidebar order.
        let tie = HistoryTotals([Self.move("2026-10-18T09:00:00Z", .spaceLens, bytes: 10),
                                 Self.move("2026-10-18T09:01:00Z", .cleanup, bytes: 10)])
        #expect(tie.modulesByBytes.map(\.module) == [.cleanup, .spaceLens])
    }

    @Test func kinds() {
        let batch = UUID()
        #expect(HistoryEntry(module: .cleanup, action: "Moved to Trash", count: 1, bytes: 1, batch: batch).kind == .movedToTrash)
        #expect(HistoryEntry(module: .cleanup, action: HistoryEntry.putBackAction, count: 1, bytes: 1,
                             restoredBatch: batch).kind == .putBack)
        #expect(HistoryEntry(module: .performance, action: "Flush DNS cache", count: 1, bytes: 0).kind == .other)
        #expect(HistoryEntry(module: .protection, action: "Revoked Full Disk Access", count: 1, bytes: 0).kind == .other)
        // Entries written before batches existed.
        #expect(HistoryEntry(module: .cleanup, action: "Moved to Trash", count: 1, bytes: 1).kind == .movedToTrash)
        #expect(HistoryEntry(module: .protection, action: "Moved privacy traces to Trash", count: 1, bytes: 1).kind == .movedToTrash)
        #expect(HistoryEntry(module: .applications, action: "Uninstalled 2 apps", count: 9, bytes: 1).kind == .movedToTrash)
        #expect(HistoryEntry(module: .performance, action: "Removed launch item", count: 1, bytes: 1).kind == .movedToTrash)
        #expect(HistoryEntry(module: .spaceLens, action: "Put back from Trash", count: 1, bytes: 1).kind == .putBack)
    }

    @Test func filterByModuleAndSearch() {
        let titles: (ModuleID) -> String = { $0 == .spaceLens ? "Space Lens" : $0.rawValue }
        let lens = HistoryTimeline.filter(Self.sample, module: .spaceLens, search: "")
        #expect(lens.count == 2 && lens.allSatisfy { $0.module == .spaceLens })
        #expect(HistoryTimeline.filter(Self.sample, module: nil, search: "  dns ").map(\.action) == ["Flush DNS cache"])
        #expect(HistoryTimeline.filter(Self.sample, module: nil, search: "space lens", moduleTitle: titles).count == 2)
        #expect(HistoryTimeline.filter(Self.sample, module: .cleanup, search: "put back").isEmpty)
        #expect(HistoryTimeline.filter(Self.sample, module: nil, search: "").count == Self.sample.count)
        #expect(HistoryTimeline.modules(in: Self.sample) == [.cleanup, .performance, .myClutter, .spaceLens])
    }

    @Test func decodesOldEntriesWithoutBatch() throws {
        let fx = try Fixture(); defer { fx.remove() }
        // As written by M1–M5 builds: no `batch`, no `restoredBatch`.
        let old = """
        [
          {"action":"Moved to Trash","bytes":224591872,"count":13,"date":"2026-10-17T09:12:44Z",
           "id":"0B9F7C1E-4D1A-4C38-9C55-2F9E8A3B1D20","module":"cleanup"},
          {"action":"Put back from Trash","bytes":224591872,"count":13,"date":"2026-10-17T09:12:52Z",
           "id":"5E1D2C3B-7A6F-4E9D-8C1B-0A2F3E4D5C6B","module":"cleanup"}
        ]
        """
        let url = try fx.file("~/Library/Application Support/Housekeeping/history.json", contents: Data(old.utf8))
        let store = HistoryStore(fileURL: url)
        #expect(store.lastError == nil)
        #expect(store.all.count == 2)
        #expect(store.all.allSatisfy { $0.batch == nil && $0.restoredBatch == nil })
        #expect(store.all.map(\.kind) == [.movedToTrash, .putBack])
        #expect(HistoryPutBack.state(of: store.all[0], ledger: [], history: store.all) == .notApplicable,
                "no batch: no Put Back, and no claim about the Trash either")

        // New entries round-trip their batch links next to the old ones.
        let batch = UUID()
        store.append(HistoryEntry(module: .spaceLens, action: "Moved to Trash", count: 1, bytes: 1, batch: batch))
        store.append(HistoryEntry(module: .spaceLens, action: HistoryEntry.putBackAction, count: 1, bytes: 1, restoredBatch: batch))
        let reloaded = HistoryStore(fileURL: url)
        #expect(reloaded.lastError == nil)
        #expect(reloaded.all.map(\.batch) == [nil, nil, batch, nil])
        #expect(reloaded.all.map(\.restoredBatch) == [nil, nil, nil, batch])
    }
}
