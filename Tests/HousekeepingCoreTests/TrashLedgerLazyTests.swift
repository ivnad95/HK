import Foundation
import Testing
@testable import HousekeepingCore

/// M26 (P24): the ledger file is read on first use, not when the ledger is created at launch, and readers still see
/// only entries whose trashed copy exists.
@Suite("TrashLedger lazy load")
struct TrashLedgerLazyTests {
    private func entry(trashed: URL) -> LedgerEntry {
        LedgerEntry(id: UUID(), batch: UUID(), date: Date(), module: .cleanup, original: "/x",
                    trashed: trashed.path, allowedRoot: "/", bytes: 1)
    }

    @Test func creatingTheLedgerDoesNotReadItsFile() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("trash-ledger.json")
        try fx.file("~/Library/Application Support/Housekeeping/trash-ledger.json", contents: Data("{oops".utf8))
        let ledger = TrashLedger(fileURL: url)
        // A corrupt file is moved aside only when it's read: still in place, no error yet.
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(ledger.lastError == nil)
        #expect(ledger.all.isEmpty)
        #expect(ledger.lastError != nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func firstUsePrunesEntriesNoLongerInTrash() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("trash-ledger.json")
        let present = try fx.file("~/.Trash/still-here.txt")
        let stale = entry(trashed: fx.resolve("~/.Trash/gone.txt"))
        let kept = entry(trashed: present)
        try JSONFile.save([stale, kept], to: url)
        let ledger = TrashLedger(fileURL: url)
        #expect(ledger.all.map(\.id) == [kept.id])
        #expect(ledger.entries(inBatch: kept.batch).map(\.id) == [kept.id])
        #expect(ledger.entries(inBatch: stale.batch).isEmpty)
    }

    @Test func preloadReadsOnceAndAppendKeepsLoadedEntries() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("trash-ledger.json")
        let present = try fx.file("~/.Trash/a.txt")
        let first = entry(trashed: present)
        try JSONFile.save([first], to: url)
        let ledger = TrashLedger(fileURL: url)
        ledger.preload()
        // Rewriting the file after the first read changes nothing: the ledger is read once per instance.
        try JSONFile.save([LedgerEntry](), to: url)
        #expect(ledger.all.map(\.id) == [first.id])
        let second = entry(trashed: try fx.file("~/.Trash/b.txt"))
        ledger.append(second)
        #expect(ledger.all.map(\.id) == [first.id, second.id])
        #expect(TrashLedger(fileURL: url).all.map(\.id) == [first.id, second.id])
        ledger.remove([first.id])
        #expect(TrashLedger(fileURL: url).all.map(\.id) == [second.id])
    }
}
