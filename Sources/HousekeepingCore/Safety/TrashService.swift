import Darwin
import Foundation

public struct TrashRequest: Sendable, Hashable {
    public let url: URL
    public let allowedRoot: URL
    /// M19: the allocated size a scan measured, and when that scan started. While fresh (`TrashService.sizeReuseWindow`)
    /// the move doesn't walk the item again just to size it (the path guard still checks it). Older sizes are measured
    /// again at move time, so a cache that grew while a result sat open is recorded at its real size.
    /// Idea from WonderBox (MIT), which reuses its scan size.
    public let knownBytes: Int64?
    public let measuredAt: Date?

    public init(url: URL, allowedRoot: URL, knownBytes: Int64? = nil, measuredAt: Date? = nil) {
        self.url = url
        self.allowedRoot = allowedRoot
        self.knownBytes = knownBytes
        self.measuredAt = measuredAt
    }

    /// `knownBytes` when it was measured within the reuse window before `now`; nil means "measure it again".
    public func reusableBytes(now: Date = Date()) -> Int64? {
        guard let knownBytes, let measuredAt else { return nil }
        return (0...TrashService.sizeReuseWindow).contains(now.timeIntervalSince(measuredAt)) ? knownBytes : nil
    }
}

public enum TrashError: Error, Sendable, CustomStringConvertible {
    case guarded(PathGuardError)
    case fileSystem(String)
    /// M18: a failed move, explained (see `TrashBlock`).
    case blocked(TrashBlock)

    public var description: String {
        switch self {
        case .guarded(let error): error.description
        case .fileSystem(let message): message
        case .blocked(let block): block.reason
        }
    }

    public var block: TrashBlock {
        switch self {
        case .guarded(.notFound): .gone
        case .guarded(let error): .guarded(error.description)
        case .fileSystem(let message): .failed(message)
        case .blocked(let block): block
        }
    }
}

public struct TrashFailure: Sendable, Identifiable {
    public var id: String { path }
    public let path: String
    public let reason: String
    /// M18: what kind of problem, so the summary can offer the next step (nil: held back on purpose).
    public let block: TrashBlock?

    public init(path: String, reason: String, block: TrashBlock? = nil) {
        self.path = path
        self.reason = reason
        self.block = block
    }
}

public struct TrashOutcome: Sendable {
    public let batch: UUID
    public let moved: [LedgerEntry]
    public let failures: [TrashFailure]
    public let persistenceWarning: String?
    public let wasStopped: Bool
    public var bytesFreed: Int64 { moved.reduce(0) { $0 + $1.bytes } }

    public init(batch: UUID, moved: [LedgerEntry], failures: [TrashFailure],
                persistenceWarning: String? = nil, wasStopped: Bool = false) {
        self.batch = batch
        self.moved = moved
        self.failures = failures
        self.persistenceWarning = persistenceWarning
        self.wasStopped = wasStopped
    }
}

public struct UndoOutcome: Sendable {
    public let restored: [LedgerEntry]
    public let failures: [TrashFailure]
}

/// The only way Housekeeper removes anything: guard → measure → `FileManager.trashItem` →
/// ledger. There is no hard delete.
public final class TrashService: Sendable {
    /// Seconds a scan's size stays good enough for the ledger and History (see `TrashRequest.reusableBytes`).
    public static let sizeReuseWindow: TimeInterval = 60

    public let pathGuard: PathGuard
    public let ledger: TrashLedger
    /// Housekeeper's privileged helper, when it's on (M8). Root-owned items in its allow-listed roots go through it.
    public let helper: HelperRoute
    /// M22 D2: one Undo at a time, so two of the same batch (a double-click, History's Put Back) never split it.
    private let undoLock = NSLock()

    public init(pathGuard: PathGuard, ledger: TrashLedger, helper: HelperRoute = HelperRoute()) {
        self.pathGuard = pathGuard
        self.ledger = ledger
        self.helper = helper
    }

    public convenience init(roots: Roots) {
        self.init(pathGuard: PathGuard(roots: roots),
                  ledger: TrashLedger(fileURL: roots.appData.appendingPathComponent("trash-ledger.json")))
    }

    /// THE removal function. Moves one item to the Trash, records it, returns the ledger entry
    /// (whose `bytes` is the allocated size freed once the Trash is emptied).
    public func moveToTrash(_ url: URL, within allowedRoot: URL, module: ModuleID, batch: UUID,
                            knownBytes: Int64? = nil) throws(TrashError) -> LedgerEntry {
        try moveOneToTrash(url, within: allowedRoot, module: module, batch: batch,
                           knownBytes: knownBytes, verifyLedger: true).entry
    }

    private func moveOneToTrash(_ url: URL, within allowedRoot: URL, module: ModuleID, batch: UUID,
                                knownBytes: Int64? = nil, unlockLocked: Bool = false, restoreAccess: Bool = false,
                                verifyLedger: Bool) throws(TrashError) -> (entry: LedgerEntry, warning: String?) {
        // Skip descendant walk before helper routing so a root-only subfolder in an allow-listed root doesn't block the helper.
        let location: URL
        do { location = try pathGuard.validate(url, within: allowedRoot, checkDescendants: false) } catch { throw .guarded(error) }
        if verifyLedger, let problem = ledger.prepareForMove() {
            throw .fileSystem(problem)
        }
        if let route = privilegedHelper(for: location, allowedRoot: allowedRoot, module: module) {
            // Helper moves still honour a confirmed unlock or restore, but only after the tree can be checked.
            // Paths this account does not own are left unchanged.
            if restoreAccess || unlockLocked {
                try prepareOwnedAccess(location, allowedRoot: allowedRoot, restoreAccess: restoreAccess,
                                       unlockLocked: unlockLocked)
            }
            return try moveWithHelper(route, location: location, allowedRoot: allowedRoot, module: module, batch: batch)
        }
        // Locks make `access` fail while the mode bits still look writable. Report the lock before an ACL denial.
        if let block = Self.flagBlock(location.path, unlockingLocked: unlockLocked) {
            throw .blocked(block)
        }
        // A folder this account owns but cannot write can't be walked for Photos libraries either. Report the
        // restorable permission, not a protected-location refusal, unless the user asked to restore access.
        // An access-control denial stays refused: chmod would change the mode and the move would still fail.
        if Self.cannotMove(location.path, ignoringUserLocks: unlockLocked) {
            if Self.ownerCanRestoreAccess(location.path) {
                if !restoreAccess { throw .blocked(.needsOwnerWrite) }
            } else if Self.ownedButAccessDenied(location.path) {
                throw .blocked(.failed(Self.ownedAccessDeniedReason))
            }
        }
        // Inspect first. Restore only the selected item and its folder when the tree cannot be walked yet, then
        // run the descendant guard. Nested permission changes happen only after that check passes.
        var inspectRestore: [(path: String, mode: mode_t)] = []
        if restoreAccess, !Self.canInspect(location.path) {
            inspectRestore = Self.restoreOwnerAccess(location.path, includeDescendants: false)
        }
        let directLocation: URL
        do {
            directLocation = try pathGuard.validate(url, within: allowedRoot, checkDescendants: true)
        } catch {
            Self.revertModes(inspectRestore)
            throw .guarded(error)
        }
        if restoreAccess {
            _ = Self.restoreOwnerAccess(directLocation.path, includeDescendants: true)
        }
        if unlockLocked {
            Self.clearUserLocks(directLocation.path)
        }
        var original = stat()
        guard lstat(directLocation.path, &original) == 0 else { throw .fileSystem("The item changed; nothing was moved.") }
        let bytes: Int64
        let target: URL
        if let knownBytes {
            bytes = knownBytes
            target = directLocation
        } else {
            bytes = FileWalker().measure(directLocation).allocated
            // Recheck the original path after sizing; Foundation's URL-based Trash API
            // still has a race between this check and the move.
            do { target = try pathGuard.validate(url, within: allowedRoot, checkDescendants: true) } catch { throw .guarded(error) }
            var current = stat()
            guard target.path == directLocation.path, lstat(target.path, &current) == 0,
                  current.st_dev == original.st_dev, current.st_ino == original.st_ino,
                  current.st_mode & S_IFMT == original.st_mode & S_IFMT else {
                throw .fileSystem("The item changed since it was checked; nothing was moved.")
            }
        }
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: target, resultingItemURL: &resulting)
        } catch {
            // A file that was busy can move once the holder lets go. Retry once, then explain.
            if Self.isBusy(error) {
                Thread.sleep(forTimeInterval: 0.2)
                resulting = nil
                do {
                    try FileManager.default.trashItem(at: target, resultingItemURL: &resulting)
                } catch {
                    let block = blocker(for: target, within: allowedRoot, module: module,
                                        unlockingLocked: unlockLocked, restoringAccess: restoreAccess) ?? Self.classify(error)
                    coreLog.error("trash failed: \(target.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    throw .blocked(block)
                }
            } else {
                // M18: say why in plain words: the pre-check's reason if it has one, else the error's kind.
                let block = blocker(for: target, within: allowedRoot, module: module,
                                    unlockingLocked: unlockLocked, restoringAccess: restoreAccess) ?? Self.classify(error)
                coreLog.error("trash failed: \(target.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                throw .blocked(block)
            }
        }
        guard let trashed = resulting as URL? else {
            throw .fileSystem("Moved to the \(TrashWording.name), but macOS didn't report where; it can't be undone from HouseKeeper.")
        }
        var trashedInfo = stat()
        let hasIdentity = lstat(trashed.path, &trashedInfo) == 0
        let volumeUUID = hasIdentity ? PathUtils.persistentVolumeUUID(for: trashed.deletingLastPathComponent().path) : nil
        let entry = LedgerEntry(id: UUID(), batch: batch, date: Date(), module: module,
                                original: target.path, trashed: trashed.path,
                                allowedRoot: allowedRoot.path, bytes: bytes,
                                device: hasIdentity ? UInt64(trashedInfo.st_dev) : nil,
                                inode: hasIdentity ? UInt64(trashedInfo.st_ino) : nil,
                                volumeUUID: volumeUUID)
        let warning = ledger.append(entry)
        return (entry, warning)
    }

    /// Moves a batch. Items nested inside another requested item are folded into it.
    /// With `unlockLocked` (the confirm sheet's "Unlock and move"), user-settable lock flags on the item, its folder
    /// and anything inside it are cleared first; system-level flags and other accounts' items still don't move.
    /// With `restoreAccess` (the confirm sheet's "Restore access and Move"), owner write is restored on paths this
    /// account owns, then the move proceeds. Other accounts' files stay untouched.
    public func moveToTrash(_ requests: [TrashRequest], module: ModuleID,
                            batch: UUID = UUID(), unlockLocked: Bool = false, restoreAccess: Bool = false,
                            progress: (@Sendable (_ done: Int, _ total: Int, _ current: String) -> Void)? = nil,
                            shouldStop: (@Sendable () -> Bool)? = nil) -> TrashOutcome {
        let unique = Self.removingNested(requests)
        if !unique.isEmpty, let problem = ledger.prepareForMove() {
            let failures = unique.map { TrashFailure(path: $0.url.path, reason: problem, block: .failed(problem)) }
            progress?(unique.count, unique.count, "")
            return TrashOutcome(batch: batch, moved: [], failures: failures)
        }
        var moved: [LedgerEntry] = []
        var failures: [TrashFailure] = []
        var warning: String?
        var wasStopped = false
        for (index, request) in unique.enumerated() {
            if shouldStop?() == true {
                wasStopped = true
                break
            }
            if warning != nil {
                break
            }
            progress?(index, unique.count, request.url.path)
            do {
                let result = try moveOneToTrash(request.url, within: request.allowedRoot, module: module, batch: batch,
                                                knownBytes: request.reusableBytes(), unlockLocked: unlockLocked,
                                                restoreAccess: restoreAccess, verifyLedger: false)
                moved.append(result.entry)
                warning = Self.combineWarnings(warning, result.warning)
            } catch {
                failures.append(TrashFailure(path: request.url.path, reason: error.description, block: error.block))
            }
        }
        progress?(unique.count, unique.count, "")
        return TrashOutcome(batch: batch, moved: moved, failures: failures, persistenceWarning: warning, wasStopped: wasStopped)
    }

    static func combineWarnings(_ current: String?, _ next: String?) -> String? {
        guard let next, !next.isEmpty else { return current }
        guard let current, !current.isEmpty else { return next }
        return current.contains(next) ? current : "\(current) \(next)"
    }

    /// Puts a batch back where it came from. Never overwrites, never creates missing folders.
    public func undo(batch: UUID) -> UndoOutcome {
        undoLock.lock()
        defer { undoLock.unlock() }
        var restored: [LedgerEntry] = []
        var pendingRemoval: [UUID] = []
        var failures: [TrashFailure] = []
        defer {
            if !pendingRemoval.isEmpty { ledger.remove(Set(pendingRemoval)) }
        }
        func markRestored(_ entry: LedgerEntry, immediate: Bool = false) {
            restored.append(entry)
            pendingRemoval.append(entry.id)
            if immediate || pendingRemoval.count >= 16 {
                ledger.remove(Set(pendingRemoval))
                pendingRemoval.removeAll(keepingCapacity: true)
            }
        }
        for entry in ledger.entries(inBatch: batch).reversed() {
            if let reason = restoreProblem(entry) {
                failures.append(TrashFailure(path: entry.original, reason: reason))
                continue
            }
            if entry.privileged == true {
                if let reason = restoreWithHelper(entry) {
                    failures.append(TrashFailure(path: entry.original, reason: reason))
                } else {
                    markRestored(entry, immediate: true)
                }
                continue
            }
            if let reason = restoreDirect(entry) {
                failures.append(TrashFailure(path: entry.original, reason: reason))
            } else {
                markRestored(entry)
            }
        }
        return UndoOutcome(restored: restored, failures: failures)
    }

    private func restoreDirect(_ entry: LedgerEntry) -> String? {
        let trashedParent = PathUtils.realPath((entry.trashed as NSString).deletingLastPathComponent)
        let origParent = PathUtils.realPath((entry.original as NSString).deletingLastPathComponent)
        if let trashedParent, let origParent,
           let trashDir = HelperTrashMover.Directory.open(trashedParent) {
            defer { close(trashDir.fd) }
            if let destDir = HelperTrashMover.Directory.open(origParent) {
                defer { close(destDir.fd) }
                let trashedName = (entry.trashed as NSString).lastPathComponent
                let origName = (entry.original as NSString).lastPathComponent
                var item = stat()
                guard fstatat(trashDir.fd, trashedName, &item, AT_SYMLINK_NOFOLLOW) == 0 else {
                    return errno == ENOENT || errno == ENOTDIR ? "It's no longer in the \(TrashWording.name)." : String(cString: strerror(errno))
                }
                if !PathUtils.matchesTrashedIdentity(trashedPath: entry.trashed, info: item,
                                                     device: entry.device, inode: entry.inode, volumeUUID: entry.volumeUUID) {
                    return "The item in the \(TrashWording.name) isn't the one HouseKeeper moved, so it stays there."
                }
                if trashDir.device == destDir.device {
                    if renameatx_np(trashDir.fd, trashedName, destDir.fd, origName, UInt32(RENAME_EXCL)) == 0 {
                        return nil
                    }
                    if errno != EXDEV {
                        return errno == EEXIST ? "Something else is already at the original location."
                                               : String(cString: strerror(errno))
                    }
                }
            }
        }
        let destination = origParent.map { PathUtils.join($0, (entry.original as NSString).lastPathComponent) } ?? entry.original
        do {
            try FileManager.default.moveItem(at: URL(fileURLWithPath: entry.trashed),
                                             to: URL(fileURLWithPath: destination))
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func restoreProblem(_ entry: LedgerEntry) -> String? {
        var trashedInfo = stat()
        if lstat(entry.trashed, &trashedInfo) != 0 {
            return errno == ENOENT || errno == ENOTDIR ? "It's no longer in the \(TrashWording.name)." : String(cString: strerror(errno))
        }
        if !PathUtils.matchesTrashedIdentity(trashedPath: entry.trashed, info: trashedInfo,
                                             device: entry.device, inode: entry.inode, volumeUUID: entry.volumeUUID) {
            return "The item in the \(TrashWording.name) isn't the one HouseKeeper moved, so it stays there."
        }
        let origErr = PathUtils.lstatError(entry.original)
        if origErr == 0 { return "Something else is already at the original location." }
        if origErr != ENOENT { return String(cString: strerror(origErr)) }
        let parent = (entry.original as NSString).deletingLastPathComponent
        guard let realParent = PathUtils.realPath(parent), PathUtils.isDirectory(realParent) else {
            return "The original folder no longer exists."
        }
        guard let root = PathUtils.realPath(entry.allowedRoot), PathUtils.isInside(realParent, root) else {
            return "The original folder has moved."
        }
        if realParent != root {
            do {
                try pathGuard.checkDenyRules(realParent, includeAncestors: false)
            } catch {
                return error.description
            }
        }
        let name = (entry.original as NSString).lastPathComponent
        do {
            try pathGuard.checkDenyRules(PathUtils.join(realParent, name))
        } catch {
            return error.description
        }
        return nil
    }

    /// Validates descendants, then restores owner access or clears user locks on paths this account owns.
    private func prepareOwnedAccess(_ location: URL, allowedRoot: URL, restoreAccess: Bool,
                                    unlockLocked: Bool) throws(TrashError) {
        if restoreAccess, Self.cannotMove(location.path), Self.ownedButAccessDenied(location.path),
           !Self.ownerCanRestoreAccess(location.path) {
            throw .blocked(.failed(Self.ownedAccessDeniedReason))
        }
        var inspectRestore: [(path: String, mode: mode_t)] = []
        if restoreAccess, !Self.canInspect(location.path) {
            inspectRestore = Self.restoreOwnerAccess(location.path, includeDescendants: false)
        }
        do {
            _ = try pathGuard.validate(location, within: allowedRoot, checkDescendants: true)
        } catch {
            Self.revertModes(inspectRestore)
            throw .guarded(error)
        }
        if restoreAccess {
            _ = Self.restoreOwnerAccess(location.path, includeDescendants: true)
        }
        if unlockLocked {
            Self.clearUserLocks(location.path)
        }
    }

    /// True when this account can list a folder, so the Photos-library walk can run.
    static func canInspect(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        guard info.st_mode & S_IFMT == S_IFDIR else { return true }
        return access(path, R_OK | X_OK) == 0
    }

    /// Restores owner read/write (and execute on folders) on `path` and its folder when this account owns them.
    /// With `includeDescendants`, also walks inside, skipping Photos libraries. Symlinks aren't followed; another
    /// account's items are left alone. Never deletes. Returns the previous modes so a refused inspect can be undone.
    @discardableResult
    static func restoreOwnerAccess(_ path: String, includeDescendants: Bool = true) -> [(path: String, mode: mode_t)] {
        var changed: [(path: String, mode: mode_t)] = []
        let parent = (path as NSString).deletingLastPathComponent
        if parent != path, let previous = addOwnerAccessIfOwned(parent) {
            changed.append((parent, previous))
        }
        func restoreTree(_ path: String, depth: Int) {
            guard depth < 64 else { return }
            var info = stat()
            guard lstat(path, &info) == 0 else { return }
            let type = info.st_mode & S_IFMT
            if type == S_IFLNK { return }
            let name = (path as NSString).lastPathComponent
            if PathGuard.isPhotosLibrary(name) { return }
            if let previous = addOwnerAccessIfOwned(path) {
                changed.append((path, previous))
            }
            guard includeDescendants, type == S_IFDIR, let dir = opendir(path) else { return }
            defer { closedir(dir) }
            while let entry = readdir(dir) {
                let child = withUnsafePointer(to: entry.pointee.d_name) { pointer in
                    pointer.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
                }
                if child == "." || child == ".." { continue }
                restoreTree(PathUtils.join(path, child), depth: depth + 1)
            }
        }
        restoreTree(path, depth: 0)
        return changed
    }

    static func revertModes(_ changes: [(path: String, mode: mode_t)]) {
        for change in changes.reversed() {
            chmod(change.path, change.mode)
        }
    }

    /// Adds `u+rw` (and `u+x` on a folder) when this account owns `path`. Existing bits stay.
    /// Returns the previous permission bits when a change was made.
    private static func addOwnerAccessIfOwned(_ path: String) -> mode_t? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_uid == getuid() else { return nil }
        let type = info.st_mode & S_IFMT
        guard type == S_IFDIR || type == S_IFREG else { return nil }
        let previous = info.st_mode & 0o7777
        var mode = previous
        let needed: mode_t = type == S_IFDIR ? (S_IRUSR | S_IWUSR | S_IXUSR) : (S_IRUSR | S_IWUSR)
        guard mode & needed != needed else { return nil }
        mode |= needed
        guard chmod(path, mode) == 0 else { return nil }
        return previous
    }

    /// Clears the lock flags this account may clear (`UF_IMMUTABLE`, `UF_APPEND`) on `path`, its folder when this
    /// account owns it, and every folder/file inside it. Symlinks aren't followed; another account's items and
    /// system-level flags (`SF_*`) are left alone. Never deletes anything.
    static func clearUserLocks(_ path: String) {
        let editable: UInt32 = UInt32(UF_IMMUTABLE | UF_APPEND)
        let parent = (path as NSString).deletingLastPathComponent
        if parent != path {
            var parentInfo = stat()
            if lstat(parent, &parentInfo) == 0, parentInfo.st_uid == getuid(),
               parentInfo.st_flags & editable != 0 {
                lchflags(parent, parentInfo.st_flags & ~editable)
            }
        }
        func clearTree(_ path: String, depth: Int) {
            guard depth < 64 else { return }
            var info = stat()
            guard lstat(path, &info) == 0 else { return }
            let type = info.st_mode & S_IFMT
            if type == S_IFLNK { return }
            if info.st_uid == getuid(), info.st_flags & editable != 0 {
                lchflags(path, info.st_flags & ~editable)
                info.st_flags &= ~editable
            }
            guard type == S_IFDIR, let dir = opendir(path) else { return }
            defer { closedir(dir) }
            while let entry = readdir(dir) {
                let name = withUnsafePointer(to: entry.pointee.d_name) { pointer in
                    pointer.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." || PathGuard.isPhotosLibrary(name) { continue }
                clearTree(PathUtils.join(path, name), depth: depth + 1)
            }
        }
        clearTree(path, depth: 0)
    }

    static func removingNested(_ requests: [TrashRequest]) -> [TrashRequest] {
        var keptPaths = Set<String>()
        var kept: [TrashRequest] = []
        // Shortest paths first, so a parent is always seen before its children.
        for request in requests.sorted(by: { $0.url.path.count < $1.url.path.count }) {
            let path = PathUtils.normalize(request.url.path)
            var ancestor = (path as NSString).deletingLastPathComponent
            var nested = false
            while ancestor.count > 1 {
                if keptPaths.contains(ancestor) { nested = true; break }
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            if nested || !keptPaths.insert(path).inserted { continue }
            kept.append(request)
        }
        return kept
    }
}
