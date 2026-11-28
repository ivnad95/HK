import Foundation
import Testing
@testable import HousekeepingCore

/// M26 (P24): `history.json` and `maintenance.json` are read on first use (or `preload()`), not when their stores are
/// created at launch. `settings.json` stays synchronous (it sets the activation policy before the first window).
@Suite("History and maintenance stores load lazily")
struct SettingsStoresLazyTests {
    @Test func historyIsReadOnFirstUse() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("history.json")
        let saved = HistoryEntry(module: .cleanup, action: "Cleaned", count: 2, bytes: 10)
        try JSONFile.save([saved], to: url)
        let store = HistoryStore(fileURL: url)
        #expect(store.lastError == nil)
        #expect(store.all.map(\.id) == [saved.id])
        let added = HistoryEntry(module: .myClutter, action: "Removed", count: 1, bytes: 5)
        store.append(added)
        #expect(store.all.map(\.id) == [saved.id, added.id])
        #expect(HistoryStore(fileURL: url).all.map(\.id) == [saved.id, added.id])
    }

    @Test func corruptHistoryIsReportedOnceRead() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = try fx.file("~/Library/Application Support/Housekeeping/history.json", contents: Data("[nope".utf8))
        let store = HistoryStore(fileURL: url)
        #expect(store.lastError == nil) // nothing read yet
        store.preload()
        #expect(store.all.isEmpty)
        #expect(store.lastError != nil)
    }

    @Test func maintenanceDatesAreReadOnFirstUse() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("maintenance.json")
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        let first = MaintenanceStore(fileURL: url)
        first.recordRun(.freeMemory, at: when)
        let store = MaintenanceStore(fileURL: url)
        #expect(store.lastError == nil)
        #expect(store.lastRun(.freeMemory) == when)
        store.preload()
        #expect(store.lastRun(.freeMemory) == when)
    }
}
