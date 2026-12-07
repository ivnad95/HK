import Foundation

/// How an item would leave: as this account, through the helper, or not at all.
public enum TrashRoute: Sendable, Equatable {
    /// This account moves it (`FileManager.trashItem`).
    case direct
    /// This account can't, and the item is one the helper may move (allow-listed root, a module that may use it).
    /// Moves only while the helper is connected.
    case helper
    /// The path guard refuses it, or it's gone.
    case blocked(String)
}

/// The helper branch of `TrashService.moveToTrash` and `undo`. `TrashService` stays the one removal function: root-owned
/// items in the helper's allow-listed roots go through the helper (to the user's Trash), and are recorded in the same
/// ledger with `privileged: true`, so Undo asks the helper to put them back.
extension TrashService {
    /// Modules whose actions may use the helper: Cleanup (system caches and logs), Applications (uninstalling an app
    /// this account can't move) and Performance (`moveLaunchItemToTrash`; today only user agents can be removed, which
    /// never need it, so tests are its only callers). Space Lens, My Clutter, Protection and Smart Care keep working as
    /// the user only, even when pointed at an allow-listed folder.
    static let helperModules: Set<ModuleID> = [.cleanup, .applications, .performance]

    /// The helper, when it is on and this item needs it (this account can't move it, it lies in an allow-listed root,
    /// and the module may use the helper).
    func privilegedHelper(for location: URL, allowedRoot: URL, module: ModuleID) -> (any PrivilegedHelping)? {
        guard Self.helperModules.contains(module), let route = helper.current,
              HelperAllowList.root(for: allowedRoot.path, roots: pathGuard.roots) != nil,
              HelperAllowList.needsPrivilege(location.path) else { return nil }
        return route
    }

    /// Read-only classification for a pre-flight (the uninstaller shows it before anything moves). `moveToTrash` checks
    /// everything again when it acts. Folders aren't walked for Photos libraries here; the move does that.
    public func route(for url: URL, within allowedRoot: URL, module: ModuleID) -> TrashRoute {
        let location: URL
        do { location = try pathGuard.validate(url, within: allowedRoot, checkDescendants: false) } catch {
            return .blocked(error.description)
        }
        guard HelperAllowList.needsPrivilege(location.path), Self.helperModules.contains(module),
              HelperAllowList.root(for: allowedRoot.path, roots: pathGuard.roots) != nil else {
            return .direct // includes items the helper may not touch: tried as this account, reported if that fails
        }
        return .helper
    }

    func moveWithHelper(_ route: any PrivilegedHelping, location: URL, allowedRoot: URL, module: ModuleID,
                        batch: UUID) throws(TrashError) -> (entry: LedgerEntry, warning: String?) {
        let reply = route.perform(HelperRequest(.moveToTrash(path: location.path, allowedRoot: allowedRoot.path)))
        return try record(reply, location: location, allowedRoot: allowedRoot, module: module, batch: batch)
    }

    /// Launch daemons and agents in /Library: `launchctl bootout` and the plist to the Trash, in one helper step.
    /// Undo puts the plist back; it loads again at the next restart.
    public func moveLaunchItemToTrash(plist: URL, label: String, within allowedRoot: URL, module: ModuleID,
                                      batch: UUID) throws(TrashError) -> LedgerEntry {
        let location: URL
        do { location = try pathGuard.validate(plist, within: allowedRoot) } catch { throw .guarded(error) }
        guard let route = helper.current, HelperAllowList.root(for: allowedRoot.path, roots: pathGuard.roots) != nil else {
            throw .fileSystem("This needs HouseKeeper's helper. Turn it on in Settings › General.")
        }
        if let problem = ledger.prepareForMove() {
            throw .fileSystem(problem)
        }
        let reply = route.perform(HelperRequest(.bootoutAndTrashLaunchDaemon(label: label, plist: location.path)))
        return try record(reply, location: location, allowedRoot: allowedRoot, module: module, batch: batch).entry
    }

    private func record(_ reply: HelperReply, location: URL, allowedRoot: URL, module: ModuleID,
                        batch: UUID) throws(TrashError) -> (entry: LedgerEntry, warning: String?) {
        guard reply.succeeded, let trashed = reply.trashedPath else { throw .fileSystem(reply.message) }
        let entry = LedgerEntry(id: UUID(), batch: batch, date: Date(), module: module,
                                original: reply.originalPath ?? location.path, trashed: trashed,
                                allowedRoot: allowedRoot.path,
                                bytes: reply.bytes ?? FileWalker().measure(URL(fileURLWithPath: trashed)).allocated,
                                privileged: true)
        let ledgerWarning = ledger.append(entry)
        return (entry, Self.combineWarnings(reply.warning, ledgerWarning))
    }

    /// Nil when the helper put the entry back; otherwise the reason it didn't.
    func restoreWithHelper(_ entry: LedgerEntry) -> String? {
        guard let route = helper.current else {
            return "HouseKeeper's helper moved this. Turn the helper on in Settings › General to put it back."
        }
        let reply = route.perform(HelperRequest(.restore(trashed: entry.trashed, original: entry.original,
                                                         allowedRoot: entry.allowedRoot)))
        return reply.succeeded ? nil : reply.message
    }
}
