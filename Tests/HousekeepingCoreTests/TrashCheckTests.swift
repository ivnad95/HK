import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// M18: the read-only pre-check, explained failures, the menu-bar hold-back and partial results. Moves go to the
/// user's Trash (that's what `trashItem` does) and are always put back with Undo, like `TrashServiceTests`.
@Suite("TrashCheck", .serialized)
struct TrashCheckTests {
    func makeService(_ fx: Fixture) -> TrashService {
        TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                     ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")))
    }

    @Test func preCheckFindsWhatWontMove() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let fine = try fx.file("~/Library/Caches/fine/a.bin", bytes: 1_000).deletingLastPathComponent()
        let locked = try fx.file("~/Library/Caches/locked.bin", bytes: 1_000)
        try fx.flag(locked, UF_IMMUTABLE)
        let inLockedFolder = try fx.file("~/Library/Caches/frozen/inner.bin", bytes: 1_000)
        try fx.flag(inLockedFolder.deletingLastPathComponent(), UF_IMMUTABLE)
        let readOnlyFolder = try fx.file("~/Library/Caches/readonly/x.bin", bytes: 1_000).deletingLastPathComponent()
        fx.lock(readOnlyFolder) // chmod 000: a folder can't move without write access to itself
        let keychains = try fx.file("~/Library/Keychains/login.keychain-db", bytes: 1_000)

        #expect(service.blocker(for: fine, within: caches, module: .cleanup) == nil)
        #expect(service.blocker(for: locked, within: caches, module: .cleanup) == .locked)
        #expect(service.blocker(for: inLockedFolder, within: inLockedFolder.deletingLastPathComponent(), module: .cleanup) == .locked)
        #expect(service.blocker(for: readOnlyFolder, within: caches, module: .cleanup) == .needsOwnerWrite)
        #expect(service.blocker(for: readOnlyFolder, within: caches, module: .cleanup, restoringAccess: true) == nil)
        #expect(service.blocker(for: caches.appendingPathComponent("gone"), within: caches, module: .cleanup) == .gone)
        guard case .guarded = service.blocker(for: keychains, within: fx.home, module: .cleanup) else {
            Issue.record("Keychains must be refused by the path guard")
            return
        }
        #expect(TrashBlock.locked.reason.contains("Get Info"))
        #expect(TrashBlock.needsAdministrator(helperCanHelp: true).reason.contains("helper"))
        #expect(TrashBlock.needsOwnerWrite.nextStep == "Restore access")
        #expect(TrashBlock.inUse.nextStep == "In use")
    }

    @Test func confirmationPreflightChecksProtectedDescendants() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let large = try fx.file("~/Library/Caches/large/backup.photoslibrary/original.bin", bytes: 19_000)
            .deletingLastPathComponent().deletingLastPathComponent()
        let fine = try fx.file("~/Library/Caches/ready.bin", bytes: 1_000)

        // Cheap selection preview avoids an expensive walk; the confirmation must not promise this folder.
        #expect(service.blocker(for: large, within: caches, module: .cleanup) == nil)
        guard case .guarded(let reason) = service.blocker(for: large, within: caches, module: .cleanup,
                                                           checkDescendants: true) else {
            Issue.record("Confirmation must refuse a folder containing a protected Photos library")
            return
        }
        #expect(reason.contains("Photos library"))
        #expect(service.blocker(for: fine, within: caches, module: .cleanup, checkDescendants: true) == nil)
        #expect(FileManager.default.fileExists(atPath: large.path))
        #expect(FileManager.default.fileExists(atPath: fine.path))

        // The guard must still protect the large folder if the filesystem changes after preflight.
        let outcome = service.moveToTrash([TrashRequest(url: large, allowedRoot: caches),
                                           TrashRequest(url: fine, allowedRoot: caches)], module: .cleanup)
        #expect(outcome.moved.map(\.original) == [fine.path])
        #expect(outcome.failures.count == 1)
        let receipt = CleanupReceipt(selected: [.init(path: large.path, bytes: 19_000),
                                                .init(path: fine.path, bytes: 1_000)], outcome: outcome)
        #expect(receipt.selectedBytes == 20_000)
        #expect(receipt.notMovedBytes == 19_000)
        #expect(receipt.notMovedCount == 1 && receipt.movedCount == 1)
        #expect(FileManager.default.fileExists(atPath: large.path))
        let undo = service.undo(batch: outcome.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == 1)
    }

    @Test func lockedItemStaysAndIsExplained() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let locked = try fx.file("~/Library/Caches/locked.bin", bytes: 2_000)
        try fx.flag(locked, UF_IMMUTABLE)
        let movable = try fx.file("~/Library/Caches/ok/b.bin", bytes: 3_000).deletingLastPathComponent()

        let outcome = service.moveToTrash([TrashRequest(url: locked, allowedRoot: caches),
                                           TrashRequest(url: movable, allowedRoot: caches)], module: .cleanup)
        #expect(outcome.moved.map(\.original) == [movable.path])
        #expect(outcome.failures.count == 1 && outcome.failures[0].block == .locked)
        #expect(outcome.failures[0].reason == TrashBlock.locked.reason)
        #expect(FileManager.default.fileExists(atPath: locked.path))
        #expect(service.ledger.entries(inBatch: outcome.batch).count == 1) // only what moved is in the ledger

        let undo = service.undo(batch: outcome.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == 1)
        #expect(FileManager.default.fileExists(atPath: movable.appendingPathComponent("b.bin").path))
        #expect(service.ledger.all.isEmpty)
    }

    @Test func failuresAreClassifiedInPlainWords() {
        func posix(_ code: Int32) -> NSError {
            NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError,
                    userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(code))])
        }
        #expect(TrashService.classify(posix(EPERM)) == .needsFullDiskAccess)
        #expect(TrashService.classify(posix(EACCES)) == .needsAdministrator(helperCanHelp: false))
        #expect(TrashService.classify(posix(EBUSY)) == .inUse)
        #expect(TrashService.classify(posix(ENOENT)) == .gone)
        #expect(TrashService.classify(NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)) == .gone)
        #expect(TrashService.classify(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteVolumeReadOnlyError))
                == .failed("The disk is read-only."))
        #expect(TrashError.guarded(.notFound("/x")).block == .gone)
        #expect(TrashError.fileSystem("Odd").block == .failed("Odd"))
    }

    @Test func menuBarCleanHoldsBackCachesOfOpenApps() throws {
        let group = CategoryGroup(id: "g", title: "G", symbol: "trash", summary: "")
        let info = CategoryInfo(id: "userCaches", group: group, title: "User Caches", symbol: "archivebox",
                                explanation: "", actionable: true)
        func item(_ name: String, owner: String, quitFirst: Bool) -> ScanItem {
            var item = ScanItem(url: URL(fileURLWithPath: "/fx/Caches/\(name)"), allowedRoot: URL(fileURLWithPath: "/fx/Caches"),
                                allocatedSize: 1_000, logicalSize: 1_000, category: info.id, ownerBundleID: owner,
                                ownerName: owner, risk: .safe, isDirectory: true, canTrash: true)
            item.quitOwnerFirst = quitFirst
            return item
        }
        let items = [item("open", owner: "com.open.app", quitFirst: true), item("closed", owner: "com.closed.app", quitFirst: true),
                     item("log", owner: "com.open.app", quitFirst: false)]
        let result = ModuleResult(module: .cleanup, categories: [CategoryResult(info: info, items: items)],
                                  startedAt: Date(), finishedAt: Date())
        var clean = QuickClean()
        clean.startScan()
        clean.finishScan(result)
        _ = clean.requestConfirmation()
        let confirmedValue = clean.confirm()
        let confirmed = try #require(confirmedValue)
        let stub = StubCompanionTrash()
        let fx = try Fixture(); defer { fx.remove() }
        let outcome = QuickCleanAction.perform(confirmed, trash: stub, history: HistoryStore(roots: fx.roots),
                                               openApps: ["com.open.app"])
        #expect(stub.moveCalls.first?.requests.map(\.url.lastPathComponent) == ["closed", "log"])
        #expect(outcome.failures.map { ($0.path as NSString).lastPathComponent } == ["open"])
        #expect(outcome.failures.first?.reason.contains("was open") == true)
    }

    @Test func partialResultsPublishPlaceholdersThenFill() {
        let progress = ScanProgress()
        let collector = PartialResults(started: Date(), progress: progress)
        collector.add(CategoryResult(info: CleanupCatalog.userLogs))
        #expect(progress.partial == nil) // nothing before the deadline
        collector.deadlinePassed()
        let first = progress.partial
        #expect(first?.version == 1)
        let waiting = first?.result.categories.filter(\.isMeasuring).map(\.id) ?? []
        #expect(waiting.count == CleanupCatalog.all.count - 1 && !waiting.contains("userLogs"))
        #expect(first?.result.isPartial == true)
        #expect(first?.result.categories.map(\.id) == CleanupCatalog.all.map(\.id)) // display order
        collector.add(CategoryResult(info: CleanupCatalog.packageCaches))
        #expect(progress.partial?.version == 2)
        for info in CleanupCatalog.all where info.id != "userLogs" && info.id != "packageCaches" {
            collector.add(CategoryResult(info: info))
        }
        #expect(progress.partial?.result.isPartial == true) // the complete result arrives as the scan's return value
    }

    @Test func fillingKeepsWhatWasAlreadyShown() {
        let shown = CategoryResult(info: CleanupCatalog.userCaches, items: [])
        var measuring = CategoryResult(info: CleanupCatalog.packageCaches)
        measuring.isMeasuring = true
        let partial = ModuleResult(module: .cleanup, categories: [shown, measuring], startedAt: Date(), finishedAt: Date())
        let npm = ScanItem(url: URL(fileURLWithPath: "/fx/.npm/_cacache"), allowedRoot: URL(fileURLWithPath: "/fx/.npm"),
                           allocatedSize: 5, logicalSize: 5, category: "packageCaches", risk: .review, isDirectory: true,
                           canTrash: true)
        let cacheItem = ScanItem(url: URL(fileURLWithPath: "/fx/Caches/a"), allowedRoot: URL(fileURLWithPath: "/fx/Caches"),
                                 allocatedSize: 9, logicalSize: 9, category: "userCaches", risk: .safe, isDirectory: true,
                                 canTrash: true)
        let final = ModuleResult(module: .cleanup,
                                 categories: [CategoryResult(info: CleanupCatalog.userCaches, items: [cacheItem]),
                                              CategoryResult(info: CleanupCatalog.packageCaches, items: [npm])],
                                 startedAt: Date(), finishedAt: Date())
        let filled = partial.filling(from: final)
        #expect(!filled.isPartial)
        #expect(filled.categories[0].items.isEmpty) // already shown (maybe cleaned meanwhile): unchanged
        #expect(filled.categories[1].items.map(\.id) == [npm.id])
    }
}

extension TrashCheckTests {
    /// M19: a move reuses a fresh scan size instead of walking the item again; without one it still measures.
    /// Review fix: a size older than the reuse window (or with no scan time) is measured again at move time.
    @Test func knownBytesSkipTheSizingWalkOnlyWhileFresh() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let known = try fx.file("~/Library/Caches/known/a.bin", bytes: 50_000).deletingLastPathComponent()
        let stale = try fx.file("~/Library/Caches/stale/c.bin", bytes: 40_000).deletingLastPathComponent()
        let undated = try fx.file("~/Library/Caches/undated/d.bin", bytes: 20_000).deletingLastPathComponent()
        let measured = try fx.file("~/Library/Caches/measured/b.bin", bytes: 30_000).deletingLastPathComponent()
        let old = Date().addingTimeInterval(-(TrashService.sizeReuseWindow + 5))
        let outcome = service.moveToTrash([
            TrashRequest(url: known, allowedRoot: caches, knownBytes: 12_345, measuredAt: Date()),
            TrashRequest(url: stale, allowedRoot: caches, knownBytes: 111, measuredAt: old),
            TrashRequest(url: undated, allowedRoot: caches, knownBytes: 222),
            TrashRequest(url: measured, allowedRoot: caches),
        ], module: .cleanup)
        #expect(outcome.failures.isEmpty)
        func bytes(_ url: URL) -> Int64 { outcome.moved.first { $0.original == url.path }?.bytes ?? 0 }
        #expect(bytes(known) == 12_345)
        #expect(bytes(stale) >= 40_000)
        #expect(bytes(undated) >= 20_000)
        #expect(bytes(measured) >= 30_000)
        let undo = service.undo(batch: outcome.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == 4)
    }

    @Test func reusableBytesWindow() {
        let url = URL(fileURLWithPath: "/tmp/x")
        let now = Date()
        func request(_ age: TimeInterval?) -> TrashRequest {
            TrashRequest(url: url, allowedRoot: url, knownBytes: 9, measuredAt: age.map { now.addingTimeInterval(-$0) })
        }
        #expect(request(0).reusableBytes(now: now) == 9)
        #expect(request(TrashService.sizeReuseWindow).reusableBytes(now: now) == 9)
        #expect(request(TrashService.sizeReuseWindow + 1).reusableBytes(now: now) == nil)
        #expect(request(-30).reusableBytes(now: now) == nil) // a clock that moved back: measure
        #expect(request(nil).reusableBytes(now: now) == nil)
    }

    @Test func ownerWriteCanBeRestoredThenMoved() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let folder = try fx.file("~/Library/Caches/readonly/x.bin", bytes: 1_000).deletingLastPathComponent()
        fx.lock(folder)

        #expect(service.blocker(for: folder, within: caches, module: .cleanup) == .needsOwnerWrite)
        let plain = service.moveToTrash([TrashRequest(url: folder, allowedRoot: caches)], module: .cleanup)
        #expect(plain.moved.isEmpty)
        #expect(plain.failures.first?.block == .needsOwnerWrite)
        #expect(FileManager.default.fileExists(atPath: folder.path))

        let restored = service.moveToTrash([TrashRequest(url: folder, allowedRoot: caches)], module: .cleanup,
                                           restoreAccess: true)
        #expect(restored.failures.isEmpty)
        #expect(restored.moved.count == 1)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        let undo = service.undo(batch: restored.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == 1)
    }

    @Test func nestedLockIsFoundWhenDescendantsAreChecked() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let folder = try fx.dir("~/Library/Caches/nested")
        let inner = try fx.file("~/Library/Caches/nested/held.bin", bytes: 1_000)
        try fx.flag(inner, UF_IMMUTABLE)

        #expect(service.blocker(for: folder, within: caches, module: .cleanup, checkDescendants: true) == .locked)
        #expect(service.blocker(for: folder, within: caches, module: .cleanup, unlockingLocked: true,
                                checkDescendants: true) == nil)
        let moved = service.moveToTrash([TrashRequest(url: folder, allowedRoot: caches)], module: .cleanup,
                                        unlockLocked: true)
        #expect(moved.failures.isEmpty && moved.moved.count == 1)
        let undo = service.undo(batch: moved.batch)
        #expect(undo.failures.isEmpty)
    }

    @Test func keychainsAndPhotosStayProtectedAfterRestoreFlags() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let keychains = try fx.file("~/Library/Keychains/login.keychain-db", bytes: 1_000)
        let photos = try fx.file("~/Pictures/Library.photoslibrary/original.bin", bytes: 1_000)
            .deletingLastPathComponent()
        guard case .guarded = service.blocker(for: keychains, within: fx.home, module: .myClutter,
                                               unlockingLocked: true, restoringAccess: true, checkDescendants: true) else {
            Issue.record("Keychains must stay refused")
            return
        }
        guard case .guarded = service.blocker(for: photos, within: fx.home, module: .myClutter,
                                               unlockingLocked: true, restoringAccess: true, checkDescendants: true) else {
            Issue.record("Photos libraries must stay refused")
            return
        }
    }

    @Test func restoreAccessDoesNotChmodInsideAPhotosLibrary() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let folder = try fx.dir("~/Library/Caches/with-photos")
        let inner = try fx.file("~/Library/Caches/with-photos/Library.photoslibrary/original.bin", bytes: 1_000)
        fx.lock(inner)
        var before = stat()
        #expect(lstat(inner.path, &before) == 0)

        let outcome = service.moveToTrash([TrashRequest(url: folder, allowedRoot: try fx.dir("~/Library/Caches"))],
                                          module: .cleanup, restoreAccess: true)
        #expect(outcome.moved.isEmpty)
        #expect(outcome.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        var after = stat()
        #expect(lstat(inner.path, &after) == 0)
        #expect(after.st_mode & 0o777 == before.st_mode & 0o777)

        fx.lock(folder)
        var folderBefore = stat()
        #expect(lstat(folder.path, &folderBefore) == 0)
        let blocked = service.moveToTrash([TrashRequest(url: folder, allowedRoot: try fx.dir("~/Library/Caches"))],
                                          module: .cleanup, restoreAccess: true)
        #expect(blocked.moved.isEmpty)
        var folderAfter = stat()
        #expect(lstat(folder.path, &folderAfter) == 0)
        #expect(folderAfter.st_mode & 0o777 == folderBefore.st_mode & 0o777)
        chmod(folder.path, 0o755) // the refused inspect restore must not leave the folder open
        var innerAfter = stat()
        #expect(lstat(inner.path, &innerAfter) == 0)
        #expect(innerAfter.st_mode & 0o777 == before.st_mode & 0o777)
    }

    @Test func restoringAccessStillReportsAReadableProtectedDescendant() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let folder = try fx.file("~/Library/Caches/readable-photos/Library.photoslibrary/original.bin", bytes: 1_000)
            .deletingLastPathComponent().deletingLastPathComponent()
        guard case .guarded = service.blocker(for: folder, within: caches, module: .cleanup,
                                               restoringAccess: true, checkDescendants: true) else {
            Issue.record("Restore access must still refuse a folder that contains a Photos library")
            return
        }
    }

    @Test func ownedItemDeniedByACLIsNotCalledAnotherAccount() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let folder = try fx.dir("~/Library/Caches/acl-denied")
        let item = try fx.file("~/Library/Caches/acl-denied/blob.bin", bytes: 100)
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "user:\(NSUserName()) deny write,delete,add_file,add_subdirectory,delete_child", folder.path]
        try chmod.run()
        chmod.waitUntilExit()
        #expect(chmod.terminationStatus == 0)
        defer {
            let clear = Process()
            clear.executableURL = URL(fileURLWithPath: "/bin/chmod")
            clear.arguments = ["-N", folder.path]
            try? clear.run()
            clear.waitUntilExit()
        }
        let block = service.blocker(for: item, within: caches, module: .cleanup)
        #expect(block != .needsAdministrator(helperCanHelp: false))
        #expect(block != .needsOwnerWrite)
        #expect(service.blocker(for: item, within: caches, module: .cleanup, restoringAccess: true) != nil)
        if case .failed(let reason) = block {
            #expect(reason.contains("owns it"))
        } else {
            Issue.record("ACL denial on an owned folder should not be reported as another account's file")
        }
    }

    @Test func writeDenyingACLIsNotTreatedAsMissingExecute() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let folder = try fx.file("~/Library/Caches/acl-no-execute/blob.bin", bytes: 100).deletingLastPathComponent()
        #expect(chmod(folder.path, 0o644) == 0)
        try denyWriteACL(on: folder)
        defer {
            chmod(folder.path, 0o755)
            clearACL(on: folder)
        }

        let block = service.blocker(for: folder, within: caches, module: .cleanup)
        #expect(block != .needsOwnerWrite)
        #expect(block != .needsAdministrator(helperCanHelp: false))
        #expect(service.blocker(for: folder, within: caches, module: .cleanup, restoringAccess: true) != nil)
        #expect(service.blocker(for: folder, within: caches, module: .cleanup, restoringAccess: true,
                                checkDescendants: true) != nil)
        if case .failed(let reason) = block {
            #expect(reason.contains("owns it"))
        } else {
            Issue.record("A write-denying ACL must not be reported as missing execute permission")
        }

        var before = stat()
        #expect(lstat(folder.path, &before) == 0)
        let moved = service.moveToTrash([TrashRequest(url: folder, allowedRoot: caches)], module: .cleanup,
                                        restoreAccess: true)
        #expect(moved.moved.isEmpty)
        #expect(moved.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        var after = stat()
        #expect(lstat(folder.path, &after) == 0)
        #expect(after.st_mode & 0o777 == before.st_mode & 0o777)
    }

    @Test func ownedFolderMissingExecuteIsRestorable() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = makeService(fx)
        let caches = try fx.dir("~/Library/Caches")
        let folder = try fx.file("~/Library/Caches/no-execute/blob.bin", bytes: 100).deletingLastPathComponent()
        #expect(chmod(folder.path, 0o644) == 0)
        defer { chmod(folder.path, 0o755) }

        #expect(service.blocker(for: folder, within: caches, module: .cleanup) == .needsOwnerWrite)
        #expect(service.blocker(for: folder, within: caches, module: .cleanup, restoringAccess: true) == nil)
        let moved = service.moveToTrash([TrashRequest(url: folder, allowedRoot: caches)], module: .cleanup,
                                        restoreAccess: true)
        #expect(moved.failures.isEmpty && moved.moved.count == 1)
        let undo = service.undo(batch: moved.batch)
        #expect(undo.failures.isEmpty)
    }

    private func denyWriteACL(on url: URL) throws {
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "user:\(NSUserName()) deny write,delete,add_file,add_subdirectory,delete_child", url.path]
        try chmod.run()
        chmod.waitUntilExit()
        #expect(chmod.terminationStatus == 0)
    }

    private func clearACL(on url: URL) {
        let clear = Process()
        clear.executableURL = URL(fileURLWithPath: "/bin/chmod")
        clear.arguments = ["-N", url.path]
        try? clear.run()
        clear.waitUntilExit()
    }
}
