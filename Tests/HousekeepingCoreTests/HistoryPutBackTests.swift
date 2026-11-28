import Foundation
import Testing
@testable import HousekeepingCore

/// "Can put back" from the ledger, and Put Back from History on a fixture. The round trips move
/// fixture files into the user's Trash (that's what `trashItem` does) and always put them back.
@Suite("History put back", .serialized)
struct HistoryPutBackTests {
    static func ledgerEntry(batch: UUID, trashed: String, bytes: Int64 = 10) -> LedgerEntry {
        LedgerEntry(id: UUID(), batch: batch, date: Date(), module: .cleanup, original: "/fixture/original",
                    trashed: trashed, allowedRoot: "/fixture", bytes: bytes)
    }

    static func move(count: Int = 2, batch: UUID? = UUID()) -> HistoryEntry {
        HistoryEntry(module: .cleanup, action: "Moved to Trash", count: count, bytes: 20, batch: batch)
    }

    // MARK: States (stubbed Trash)

    @Test func availableWhileLedgerItemsAreInTheTrash() {
        let entry = Self.move()
        let batch = entry.batch!
        let ledger = [Self.ledgerEntry(batch: batch, trashed: "/T/a", bytes: 10),
                      Self.ledgerEntry(batch: batch, trashed: "/T/b", bytes: 15),
                      Self.ledgerEntry(batch: UUID(), trashed: "/T/other", bytes: 99)]
        let state = HistoryPutBack.state(of: entry, ledger: ledger, history: [entry]) { _ in true }
        #expect(state == .available(items: 2, bytes: 25))
        #expect(HistoryPutBack.canPutBack(entry, ledger: ledger) { _ in true })
        // Half of it was emptied: what's left can still come back.
        let partly = HistoryPutBack.state(of: entry, ledger: ledger, history: [entry]) { $0 == "/T/b" }
        #expect(partly == .available(items: 1, bytes: 15))
    }

    @Test func emptiedWhenTheLedgerEntryIsGone() {
        let entry = Self.move()
        // Pruned from the ledger (the Trash was emptied before this launch).
        #expect(HistoryPutBack.state(of: entry, ledger: [], history: [entry]) { _ in true } == .emptied)
        #expect(!HistoryPutBack.canPutBack(entry, ledger: []) { _ in true })
        // Still in the ledger, but the trashed copies are gone (emptied while the app runs).
        let ledger = [Self.ledgerEntry(batch: entry.batch!, trashed: "/T/a")]
        #expect(HistoryPutBack.state(of: entry, ledger: ledger, history: [entry]) { _ in false } == .emptied)
        #expect(!HistoryPutBack.canPutBack(entry, ledger: ledger) { _ in false })
    }

    @Test func putBackIsToldApartFromEmptied() {
        let entry = Self.move(count: 3)
        let all = HistoryEntry(module: .cleanup, action: HistoryEntry.putBackAction, count: 3, bytes: 20,
                               restoredBatch: entry.batch)
        #expect(HistoryPutBack.state(of: entry, ledger: [], history: [entry, all]) { _ in true } == .putBack(partial: false))
        let some = HistoryEntry(module: .cleanup, action: HistoryEntry.putBackAction, count: 1, bytes: 5,
                                restoredBatch: entry.batch)
        #expect(HistoryPutBack.state(of: entry, ledger: [], history: [entry, some]) { _ in true } == .putBack(partial: true))
        // Another batch's put-back says nothing about this one.
        let unrelated = HistoryEntry(module: .cleanup, action: HistoryEntry.putBackAction, count: 3, bytes: 20,
                                     restoredBatch: UUID())
        #expect(HistoryPutBack.state(of: entry, ledger: [], history: [entry, unrelated]) { _ in true } == .emptied)
    }

    @Test func notApplicableWithoutSomethingToPutBack() {
        let batch = UUID()
        let ledger = [Self.ledgerEntry(batch: batch, trashed: "/T/a")]
        let entries = [
            Self.move(count: 0, batch: batch),                                          // nothing was moved
            Self.move(batch: nil),                                                      // old entry, no batch
            HistoryEntry(module: .performance, action: "Flush DNS cache", count: 1, bytes: 0),
            HistoryEntry(module: .cleanup, action: HistoryEntry.putBackAction, count: 1, bytes: 10, restoredBatch: batch),
        ]
        let states = HistoryPutBack.states(for: entries, ledger: ledger, history: entries) { _ in true }
        #expect(entries.allSatisfy { states[$0.id] == .notApplicable })
    }

    @Test func defaultExistenceCheckLooksAtTheFileSystem() throws {
        let fx = try Fixture(); defer { fx.remove() }
        // A stand-in "trashed" file inside the fixture; nothing goes near the real Trash here.
        let trashed = try fx.file("/StandInTrash/blob.bin", bytes: 64)
        let entry = Self.move(count: 1)
        let ledger = [Self.ledgerEntry(batch: entry.batch!, trashed: trashed.path)]
        #expect(HistoryPutBack.canPutBack(entry, ledger: ledger))
        try FileManager.default.moveItem(at: trashed, to: fx.resolve("/elsewhere.bin"))
        #expect(!HistoryPutBack.canPutBack(entry, ledger: ledger))
        #expect(HistoryPutBack.state(of: entry, ledger: ledger, history: [entry]) == .emptied)
    }

    // MARK: Round trip (real Trash, fixture files, always put back)

    func makeService(_ fx: Fixture) -> TrashService {
        TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                     ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")))
    }

    @Test func putBackRoundTrip() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let history = HistoryStore(roots: fx.roots)
        let caches = try fx.dir("~/Library/Caches")
        let folder = try fx.file("~/Library/Caches/com.example.app/blob.bin", bytes: 12_000).deletingLastPathComponent()
        let log = try fx.file("~/Library/Caches/old.log", bytes: 3_000)

        // Trash → history entry with the batch (as ModuleFlow records it).
        let outcome = service.moveToTrash([TrashRequest(url: folder, allowedRoot: caches),
                                           TrashRequest(url: log, allowedRoot: caches)], module: .cleanup)
        let moved = HistoryEntry(module: .cleanup, action: "Moved to Trash", count: outcome.moved.count,
                                 bytes: outcome.bytesFreed, batch: outcome.batch)
        history.append(moved)
        #expect(outcome.moved.count == 2)
        #expect(!FileManager.default.fileExists(atPath: log.path))
        #expect(HistoryPutBack.state(of: moved, ledger: service.ledger.all, history: history.all)
            == .available(items: 2, bytes: outcome.bytesFreed))

        // Put back via History.
        let undo = try #require(HistoryPutBack.putBack(moved, trash: service, history: history))
        #expect(undo.failures.isEmpty)
        #expect(undo.restored.count == 2)
        #expect(service.ledger.all.isEmpty)
        #expect(try Data(contentsOf: folder.appendingPathComponent("blob.bin")).count == 12_000)
        #expect(try Data(contentsOf: log).count == 3_000)

        let recorded = try #require(history.all.last)
        #expect(recorded.action == HistoryEntry.putBackAction)
        #expect(recorded.kind == .putBack)
        #expect(recorded.batch == nil, "put-back entries create no batch")
        #expect(recorded.restoredBatch == outcome.batch)
        #expect(recorded.count == 2 && recorded.bytes == outcome.bytesFreed)
        #expect(HistoryPutBack.state(of: moved, ledger: service.ledger.all, history: history.all) == .putBack(partial: false))

        // Persisted: a fresh store reads both lines and the link between them.
        let reloaded = HistoryStore(roots: fx.roots)
        #expect(reloaded.all.map(\.id) == [moved.id, recorded.id])
        #expect(HistoryPutBack.state(of: moved, ledger: [], history: reloaded.all) == .putBack(partial: false))

        // Again: nothing left, nothing recorded.
        let again = try #require(HistoryPutBack.putBack(moved, trash: service, history: history))
        #expect(again.restored.isEmpty && again.failures.isEmpty)
        #expect(history.all.count == 2)
    }

    @Test func putBackNeverOverwritesAndKeepsTheRestAvailable() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let history = HistoryStore(roots: fx.roots)
        let caches = try fx.dir("~/Library/Caches")
        let item = try fx.file("~/Library/Caches/thing.bin", bytes: 1_000)
        let outcome = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        let moved = HistoryEntry(module: .cleanup, action: "Moved to Trash", count: 1, bytes: outcome.bytesFreed, batch: outcome.batch)
        history.append(moved)

        try fx.file("~/Library/Caches/thing.bin", bytes: 5)   // something new took its place
        let blocked = try #require(HistoryPutBack.putBack(moved, trash: service, history: history))
        #expect(blocked.restored.isEmpty && blocked.failures.count == 1)
        #expect(try Data(contentsOf: item).count == 5, "never overwritten")
        #expect(history.all.count == 1, "nothing came back, nothing recorded")
        #expect(HistoryPutBack.canPutBack(moved, ledger: service.ledger.all), "still in the Trash, still offered")

        // Tidy: move the newcomer aside inside the fixture, then put the original back.
        try FileManager.default.moveItem(at: item, to: caches.appendingPathComponent("newcomer.bin"))
        let restored = try #require(HistoryPutBack.putBack(moved, trash: service, history: history))
        #expect(restored.restored.count == 1)
        #expect(try Data(contentsOf: item).count == 1_000)
        #expect(service.ledger.all.isEmpty)
    }

    @Test func onlyMovesWithABatchCanBePutBack() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let history = HistoryStore(roots: fx.roots)
        #expect(HistoryPutBack.putBack(Self.move(batch: nil), trash: service, history: history) == nil)
        let dns = HistoryEntry(module: .performance, action: "Flush DNS cache", count: 1, bytes: 0, batch: nil)
        #expect(HistoryPutBack.putBack(dns, trash: service, history: history) == nil)
        #expect(history.all.isEmpty)
    }
}
