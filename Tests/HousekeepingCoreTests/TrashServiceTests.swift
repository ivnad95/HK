import Darwin
import Foundation
import os
import Testing
@testable import HousekeepingCore

/// These move fixture files into the user's Trash (that's what `trashItem` does) and always
/// put them back with Undo, so the real Trash is left as it was.
@Suite("TrashService", .serialized)
struct TrashServiceTests {
    func makeService(_ fx: Fixture) -> TrashService {
        TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                     ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")))
    }

    @Test func ledgerRoundTrip() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let item = try fx.file("~/Library/Caches/com.example.app/blob.bin", bytes: 20_000).deletingLastPathComponent()

        let outcome = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.moved.count == 1)
        #expect(outcome.bytesFreed >= 20_000)
        #expect(!FileManager.default.fileExists(atPath: item.path))
        let entry = try #require(outcome.moved.first)
        #expect(FileManager.default.fileExists(atPath: entry.trashed))

        // Persisted: a fresh ledger reads the same entry back.
        let reloaded = TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json"))
        #expect(reloaded.all.map(\.id) == [entry.id])
        #expect(reloaded.all.first?.trashed == entry.trashed)

        let undo = service.undo(batch: outcome.batch)
        #expect(undo.failures.isEmpty)
        #expect(undo.restored.count == 1)
        #expect(try Data(contentsOf: item.appendingPathComponent("blob.bin")).count == 20_000)
        #expect(service.ledger.all.isEmpty)
    }

    @Test func unavailableLedgerPreventsMove() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let caches = try fx.dir("~/Library/Caches")
        let item = try fx.file("~/Library/Caches/keep.bin")
        let notDirectory = try fx.file("/ledger-parent")
        let ledger = TrashLedger(fileURL: notDirectory.appendingPathComponent("ledger.json"))
        let service = TrashService(pathGuard: PathGuardTests.makeGuard(fx), ledger: ledger)
        let outcome = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        #expect(outcome.moved.isEmpty)
        #expect(outcome.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: item.path))
    }

    @Test func deniedItemIsNotMoved() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let keychain = try fx.file("~/Library/Keychains/login.keychain-db")
        let outcome = service.moveToTrash([TrashRequest(url: keychain, allowedRoot: fx.resolve("~/Library"))], module: .cleanup)
        #expect(outcome.moved.isEmpty)
        #expect(outcome.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: keychain.path))
        #expect(service.ledger.all.isEmpty)
    }

    @Test func symlinkEscapeIsNotMoved() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        try fx.file("/outside/precious.txt")
        let caches = try fx.dir("~/Library/Caches")
        let link = try fx.symlink("~/Library/Caches/evil", to: fx.resolve("/outside").path)
        let outcome = service.moveToTrash([TrashRequest(url: link, allowedRoot: caches)], module: .cleanup)
        #expect(outcome.moved.isEmpty && outcome.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: fx.resolve("/outside/precious.txt").path))
    }

    @Test func permissionDeniedIsReportedNotThrown() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let parent = try fx.dir("~/Library/Caches/readonly")
        let item = try fx.file("~/Library/Caches/readonly/blob.bin")
        chmod(parent.path, 0o555)
        defer { chmod(parent.path, 0o755) }
        let outcome = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        #expect(outcome.moved.isEmpty)
        #expect(outcome.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: item.path))
    }

    @Test func nestedRequestsAreFolded() {
        let root = URL(fileURLWithPath: "/r")
        let requests = ["/r/a", "/r/a b", "/r/a/c", "/r/a b/d", "/r/b", "/r/a"].map {
            TrashRequest(url: URL(fileURLWithPath: $0), allowedRoot: root)
        }
        let kept = TrashService.removingNested(requests).map(\.url.path).sorted()
        #expect(kept == ["/r/a", "/r/a b", "/r/b"])
    }

    @Test func undoNeverOverwrites() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let item = try fx.file("~/Library/Caches/thing.bin", bytes: 1_000)
        let outcome = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        try fx.file("~/Library/Caches/thing.bin", bytes: 5)
        let blocked = service.undo(batch: outcome.batch)
        #expect(blocked.restored.isEmpty && blocked.failures.count == 1)
        #expect(try Data(contentsOf: item).count == 5)
        // Tidy: move the newcomer aside inside the fixture, then put the original back.
        try FileManager.default.moveItem(at: item, to: caches.appendingPathComponent("newcomer.bin"))
        let restored = service.undo(batch: outcome.batch)
        #expect(restored.restored.count == 1)
        #expect(try Data(contentsOf: item).count == 1_000)
    }

    @Test func ledgerPrunesEntriesNoLongerInTrash() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("trash-ledger.json")
        let stale = LedgerEntry(id: UUID(), batch: UUID(), date: Date(), module: .cleanup,
                                original: "/x", trashed: fx.resolve("/no-such-file").path, allowedRoot: "/", bytes: 1)
        try JSONFile.save([stale], to: url)
        #expect(TrashLedger(fileURL: url).all.isEmpty)
    }

    @Test func corruptLedgerIsKeptAsideAndReported() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = try fx.file("~/Library/Application Support/Housekeeping/trash-ledger.json", contents: Data("{oops".utf8))
        let ledger = TrashLedger(fileURL: url)
        #expect(ledger.all.isEmpty)
        #expect(ledger.lastError != nil)
        let siblings = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(siblings.contains { $0.contains("corrupt") })
    }

    @Test func undoRefusesASwappedTrashedItemAndUnreadableLedgerStaysIntact() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let item = try fx.file("~/Library/Caches/swappable.bin", bytes: 1_000)
        let outcome = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        let entry = try #require(outcome.moved.first)
        #expect(entry.device != nil && entry.inode != nil)

        // Swap the trashed item with another file of the same name in Trash.
        let aside = fx.resolve("/swapped-aside.bin")
        try FileManager.default.moveItem(atPath: entry.trashed, toPath: aside.path)
        try Data("decoy".utf8).write(to: URL(fileURLWithPath: entry.trashed))
        let refused = service.undo(batch: outcome.batch)
        #expect(refused.restored.isEmpty && refused.failures.count == 1)
        #expect(!FileManager.default.fileExists(atPath: item.path))

        // Restore the original trashed copy so the fixture cleans up the real Trash properly.
        try FileManager.default.removeItem(atPath: entry.trashed)
        try FileManager.default.moveItem(atPath: aside.path, toPath: entry.trashed)
        let restored = service.undo(batch: outcome.batch)
        #expect(restored.failures.isEmpty && restored.restored.count == 1)

        // An unreadable ledger file must not be renamed to .corrupt- or overwritten.
        let ledgerURL = try fx.file("~/Library/Application Support/Housekeeping/trash-ledger.json",
                                    contents: Data("[]".utf8))
        fx.lock(ledgerURL)
        let unreadable = TrashLedger(fileURL: ledgerURL)
        #expect(unreadable.all.isEmpty)
        #expect(unreadable.lastError != nil)
        let files = try FileManager.default.contentsOfDirectory(atPath: ledgerURL.deletingLastPathComponent().path)
        #expect(!files.contains { $0.contains("corrupt") })
        chmod(ledgerURL.path, 0o600)
        #expect(try String(contentsOf: ledgerURL, encoding: .utf8) == "[]")

        // A trashed entry behind an unreadable folder (EACCES, not ENOENT) is kept in the ledger.
        let protectedTrash = try fx.dir("/ProtectedTrash")
        let hiddenItem = try fx.file("/ProtectedTrash/kept.bin")
        let keptEntry = LedgerEntry(id: UUID(), batch: UUID(), date: Date(), module: .cleanup,
                                    original: caches.appendingPathComponent("kept.bin").path,
                                    trashed: hiddenItem.path, allowedRoot: caches.path, bytes: 100)
        try JSONFile.save([keptEntry], to: ledgerURL)
        chmod(protectedTrash.path, 0o000)
        defer { chmod(protectedTrash.path, 0o755) }
        #expect(TrashLedger(fileURL: ledgerURL).all.map(\.id) == [keptEntry.id])
    }

    /// M22 D2: two Undos of one batch at once (a double-click, or History's Put Back meanwhile) never split it:
    /// one puts everything back, the other finds nothing. Stand-in Trash inside the fixture; the real Trash isn't used.
    @Test func concurrentUndosOfOneBatchDontSplitIt() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        for round in 0..<20 {
            let batch = UUID()
            for index in 0..<50 {
                let trashed = try fx.file("/StandInTrash/\(round)-\(index).bin", bytes: 8)
                service.ledger.append(LedgerEntry(id: UUID(), batch: batch, date: Date(), module: .cleanup,
                                                  original: caches.appendingPathComponent("\(round)-\(index).bin").path,
                                                  trashed: trashed.path, allowedRoot: caches.path, bytes: 8))
            }
            let counts = OSAllocatedUnfairLock(initialState: [Int]())
            DispatchQueue.concurrentPerform(iterations: 2) { _ in
                let restored = service.undo(batch: batch).restored.count
                counts.withLock { $0.append(restored) }
            }
            #expect(counts.withLock { $0.sorted() } == [0, 50], "round \(round)")
        }
    }

    @Test func undoAllowsRestoringSiblingsOfProtectedFoldersUnderHome() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Application Support/Housekeeping/settings.json")
        try fx.file("~/Library/Keychains/login.keychain-db")
        let cacheItem = try fx.file("~/Library/Caches/com.example.sibling/blob.bin", bytes: 64)
        let prefItem = try fx.file("~/Library/Preferences/com.example.sibling.plist", bytes: 32)
        let appSupportItem = try fx.file("~/Library/Application Support/OtherApp/data.bin", bytes: 48)
        let service = makeService(fx)

        let outcome = service.moveToTrash([
            TrashRequest(url: cacheItem.deletingLastPathComponent(), allowedRoot: fx.home),
            TrashRequest(url: prefItem, allowedRoot: fx.home),
            TrashRequest(url: appSupportItem.deletingLastPathComponent(), allowedRoot: fx.home),
        ], module: .myClutter)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.moved.count == 3)

        let undo = service.undo(batch: outcome.batch)
        #expect(undo.failures.isEmpty)
        #expect(undo.restored.count == 3)
        #expect(FileManager.default.fileExists(atPath: cacheItem.path))
        #expect(FileManager.default.fileExists(atPath: prefItem.path))
        #expect(FileManager.default.fileExists(atPath: appSupportItem.path))
    }

    @Test func undoSurvivesVolumeRenumberingAndRejectsLegacyWrongDevice() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let caches = try fx.dir("~/Library/Caches")
        let service = makeService(fx)

        let firstFile = try fx.file("~/Library/Caches/renumbered.bin", bytes: 512)
        let firstOutcome = service.moveToTrash([TrashRequest(url: firstFile, allowedRoot: caches)], module: .cleanup)
        var renumbered = try #require(firstOutcome.moved.first)
        #expect(renumbered.volumeUUID != nil)
        renumbered.device = (renumbered.device ?? 0) + 1

        let renumberedLedgerURL = fx.resolve("/renumbered-ledger.json")
        try JSONFile.save([renumbered], to: renumberedLedgerURL)
        let renumberedService = TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                                             ledger: TrashLedger(fileURL: renumberedLedgerURL))
        let restored = renumberedService.undo(batch: renumbered.batch)
        #expect(restored.failures.isEmpty && restored.restored.count == 1)
        #expect(FileManager.default.fileExists(atPath: firstFile.path))

        let secondFile = try fx.file("~/Library/Caches/legacy-wrong-dev.bin", bytes: 256)
        let secondOutcome = service.moveToTrash([TrashRequest(url: secondFile, allowedRoot: caches)], module: .cleanup)
        var legacy = try #require(secondOutcome.moved.first)
        legacy.device = (legacy.device ?? 0) + 1
        legacy.volumeUUID = nil

        let legacyLedgerURL = fx.resolve("/legacy-ledger.json")
        try JSONFile.save([legacy], to: legacyLedgerURL)
        let legacyService = TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                                         ledger: TrashLedger(fileURL: legacyLedgerURL))
        let refused = legacyService.undo(batch: legacy.batch)
        #expect(refused.restored.isEmpty && refused.failures.count == 1)
        #expect(!FileManager.default.fileExists(atPath: secondFile.path))
        #expect(FileManager.default.fileExists(atPath: legacy.trashed))

        // Tidy up the real Trash using the real service's intact entry.
        #expect(service.undo(batch: secondOutcome.batch).restored.count == 1)
    }

    @Test func unreadableSettingsAndHistoryStoresAreNotOverwrittenOnSave() throws {
        let fx = try Fixture(); defer { fx.remove() }

        let settingsURL = fx.roots.appData.appendingPathComponent("settings.json")
        var initial = AppSettings()
        initial.reduceMotion = true
        try JSONFile.save(initial, to: settingsURL)
        fx.lock(settingsURL)
        let settingsStore = SettingsStore(fileURL: settingsURL)
        #expect(settingsStore.lastError != nil)
        settingsStore.update { $0.playSounds = false }
        chmod(settingsURL.path, 0o600)
        let reloadedSettings = SettingsStore(fileURL: settingsURL)
        #expect(reloadedSettings.settings.reduceMotion == true)
        #expect(reloadedSettings.settings.playSounds == true)

        let historyURL = fx.roots.appData.appendingPathComponent("history.json")
        let savedHistory = HistoryEntry(module: .cleanup, action: "Cleaned", count: 1, bytes: 100)
        try JSONFile.save([savedHistory], to: historyURL)
        fx.lock(historyURL)
        let historyStore = HistoryStore(fileURL: historyURL)
        historyStore.append(HistoryEntry(module: .cleanup, action: "New", count: 1, bytes: 50))
        #expect(historyStore.lastError != nil)
        chmod(historyURL.path, 0o600)
        #expect(HistoryStore(fileURL: historyURL).all.map(\.id) == [savedHistory.id])
    }

    @Test func unreadableOrUnwritableLedgerBlocksMovesAndRecovers() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let caches = try fx.dir("~/Library/Caches")
        let ledgerURL = fx.roots.appData.appendingPathComponent("trash-ledger.json")
        let keptTrash = try fx.file("/StandInTrash/kept.bin", bytes: 16)
        let keptEntry = LedgerEntry(id: UUID(), batch: UUID(), date: Date(), module: .cleanup,
                                    original: caches.appendingPathComponent("kept.bin").path,
                                    trashed: keptTrash.path, allowedRoot: caches.path, bytes: 16)
        try JSONFile.save([keptEntry], to: ledgerURL)

        // 1. Unreadable ledger blocks moves and recovers when readable again.
        fx.lock(ledgerURL)
        let service = TrashService(pathGuard: PathGuardTests.makeGuard(fx), ledger: TrashLedger(fileURL: ledgerURL))
        let item = try fx.file("~/Library/Caches/blocked.bin", bytes: 64)
        let blockedRead = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        #expect(blockedRead.moved.isEmpty && blockedRead.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: item.path))
        #expect(service.ledger.lastError != nil)

        chmod(ledgerURL.path, 0o600)
        #expect(TrashLedger(fileURL: ledgerURL).all.map(\.id) == [keptEntry.id])
        let recoveredRead = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        #expect(recoveredRead.failures.isEmpty && recoveredRead.moved.count == 1)
        #expect(recoveredRead.persistenceWarning == nil)
        #expect(service.ledger.lastError == nil)
        #expect(service.ledger.all.count == 2)
        #expect(service.undo(batch: recoveredRead.batch).restored.count == 1)

        // 2. Unwritable ledger directory blocks moves and recovers when writable again.
        let appData = fx.roots.appData
        chmod(appData.path, 0o555)
        defer { chmod(appData.path, 0o755) }
        let blockedWrite = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        #expect(blockedWrite.moved.isEmpty && blockedWrite.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: item.path))
        #expect(service.ledger.lastError != nil)

        chmod(appData.path, 0o755)
        let recoveredWrite = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        #expect(recoveredWrite.failures.isEmpty && recoveredWrite.moved.count == 1)
        #expect(recoveredWrite.persistenceWarning == nil)
        #expect(service.ledger.lastError == nil)
        #expect(service.undo(batch: recoveredWrite.batch).restored.count == 1)
    }

    @Test func postMoveLedgerFailureReturnsMovedItemWithPersistenceWarning() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let caches = try fx.dir("~/Library/Caches")
        let item = try fx.file("~/Library/Caches/postmove.bin", bytes: 128)
        let service = makeService(fx)
        let appData = fx.roots.appData
        defer { chmod(appData.path, 0o755) }

        let outcome = service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup) { _, _, _ in
            // Preflight passed before the loop; lock appData right before moving the first item so append() fails post-move.
            chmod(appData.path, 0o555)
        }
        #expect(outcome.moved.count == 1)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.persistenceWarning != nil)
        #expect(service.ledger.lastError != nil)
        #expect(!FileManager.default.fileExists(atPath: item.path))

        // In-memory ledger keeps Undo working and restores the real Trash cleanly.
        chmod(appData.path, 0o755)
        let undo = service.undo(batch: outcome.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == 1)
        #expect(FileManager.default.fileExists(atPath: item.path))
    }

    @Test func lockedFolderIsBlockedThenMovedWithUnlockAndMove() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let caches = try fx.dir("~/Library/Caches")
        let folder = try fx.dir("~/Library/Caches/com.example.locked")
        let inner = try fx.file("~/Library/Caches/com.example.locked/held.bin", bytes: 8_192)
        // Lock the inner file and the folder itself, the way Finder's "Locked" checkbox does.
        #expect(chflags(inner.path, UInt32(UF_IMMUTABLE)) == 0)
        #expect(chflags(folder.path, UInt32(UF_IMMUTABLE | UF_APPEND)) == 0)
        defer { chflags(folder.path, 0); chflags(inner.path, 0) }
        let service = makeService(fx)

        #expect(service.blocker(for: folder, within: caches, module: .cleanup) == .locked)
        #expect(service.blocker(for: folder, within: caches, module: .cleanup, unlockingLocked: true) == nil)

        // As they are, the move reports the lock and touches nothing.
        let plain = service.moveToTrash([TrashRequest(url: folder, allowedRoot: caches)], module: .cleanup)
        #expect(plain.moved.isEmpty)
        #expect(plain.failures.count == 1)
        #expect(plain.failures.first?.block == .locked)
        #expect(FileManager.default.fileExists(atPath: inner.path))

        // With Unlock and move, the lock flags are cleared and the folder goes to the Trash.
        let forced = service.moveToTrash([TrashRequest(url: folder, allowedRoot: caches)], module: .cleanup,
                                         unlockLocked: true)
        #expect(forced.failures.isEmpty)
        #expect(forced.moved.count == 1)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(service.ledger.all.count == 1)

        // Undo brings it back unlocked, so it can be cleaned again.
        let undo = service.undo(batch: forced.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == 1)
        var info = stat()
        #expect(lstat(inner.path, &info) == 0)
        #expect(info.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND) == 0)
        #expect(service.blocker(for: folder, within: caches, module: .cleanup) == nil)
    }
}
