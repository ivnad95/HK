import Darwin
import Foundation

/// M18: why an item can't go to the Trash, in plain words with the next step. Found before moving (the confirm
/// sheet lists them) and again when a move fails, so the summary says what to do rather than a raw error.
public enum TrashBlock: Sendable, Equatable {
    case gone
    case locked
    case protectedByMacOS
    /// This account can't move it. `helperCanHelp`: Housekeeper's helper may move it here once it's on.
    case needsAdministrator(helperCanHelp: Bool)
    case needsFullDiskAccess
    case guarded(String)
    case failed(String)

    public var reason: String {
        switch self {
        case .gone: "It's no longer there."
        case .locked: "It's locked. Use Unlock and move, or unlock it in Finder's Get Info window, then try again."
        case .protectedByMacOS: "macOS protects it, so it can't be moved."
        case .needsAdministrator(let helperCanHelp):
            helperCanHelp ? "It belongs to the system. Turn on HouseKeeper's helper in Settings to move it."
                          : "It belongs to the system or another account, so this account can't move it."
        case .needsFullDiskAccess: "macOS blocked access. Allow HouseKeeper in Full Disk Access, then try again."
        case .guarded(let message), .failed(let message): message
        }
    }
}

extension TrashService {
    /// Read-only: what would stop this item from moving, or nil if no known blocker was found.
    /// The selection preview is cheap; the confirmation checks descendants on its worker. The move revalidates again.
    public func blocker(for url: URL, within allowedRoot: URL, module: ModuleID,
                        unlockingLocked: Bool = false, checkDescendants: Bool = false) -> TrashBlock? {
        let location: URL
        do { location = try pathGuard.validate(url, within: allowedRoot, checkDescendants: false) } catch {
            if case .notFound = error {
                // An inaccessible path is not necessarily absent. Offer the established access route only on a permission error.
                switch PathUtils.lstatError(url.path) {
                case EPERM: return .needsFullDiskAccess
                case EACCES: return .needsAdministrator(helperCanHelp: false)
                default: return .gone
                }
            }
            return .guarded(error.description)
        }
        if let block = Self.flagBlock(location.path, unlockingLocked: unlockingLocked) { return block }
        var disk = statfs()
        if statfs(location.path, &disk) == 0, disk.f_flags & UInt32(MNT_RDONLY) != 0 {
            return .failed("The disk is read-only.")
        }
        let helperMayMove = Self.helperModules.contains(module)
            && HelperAllowList.root(for: allowedRoot.path, roots: pathGuard.roots) != nil
            && HelperAllowList.needsPrivilege(location.path)
        // The already-authorised helper validates its own allowed roots and descendants when it acts.
        if helperMayMove { return helper.current == nil ? .needsAdministrator(helperCanHelp: true) : nil }
        if Self.cannotMove(location.path, ignoringUserLocks: unlockingLocked) {
            return .needsAdministrator(helperCanHelp: false)
        }
        if checkDescendants {
            do { _ = try pathGuard.validate(url, within: allowedRoot, checkDescendants: true) }
            catch {
                if case .notFound = error { return .gone }
                return .guarded(error.description)
            }
        }
        return nil
    }

    /// Flags that make a move fail: on the item, or on its folder. With `unlockingLocked`, the user-settable lock
    /// flags are ignored (the move clears them itself first); system-level immutable flags still block.
    static func flagBlock(_ path: String, unlockingLocked: Bool = false) -> TrashBlock? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT ? .gone : nil }
        let userLocks = UInt32(UF_IMMUTABLE | UF_APPEND)
        let systemLocks = UInt32(SF_IMMUTABLE | SF_APPEND)
        let locks = userLocks | systemLocks
        if info.st_flags & UInt32(SF_RESTRICTED | SF_NOUNLINK) != 0 { return .protectedByMacOS }
        if info.st_flags & locks != 0 {
            // Only locks this account can clear itself are ignored: an item owned by someone else keeps .locked.
            if !(unlockingLocked && info.st_flags & systemLocks == 0 && info.st_uid == getuid()) { return .locked }
        }
        var parent = stat()
        if stat((path as NSString).deletingLastPathComponent, &parent) == 0, parent.st_flags & locks != 0 {
            if !(unlockingLocked && parent.st_flags & systemLocks == 0 && parent.st_uid == getuid()) { return .locked }
        }
        return nil
    }

    /// Certain failures only: the folder isn't writable; a folder can't be moved without write access to itself (its
    /// ".." entry changes); or the folder is sticky and someone else owns both it and the item.
    /// With `ignoringUserLocks`, the access checks use the mode bits instead, because the lock flags a forced move
    /// clears first make `access` fail.
    static func cannotMove(_ path: String, ignoringUserLocks: Bool = false) -> Bool {
        var info = stat(), parentInfo = stat()
        let parent = (path as NSString).deletingLastPathComponent
        guard lstat(path, &info) == 0, stat(parent, &parentInfo) == 0 else { return false }
        if ignoringUserLocks {
            if !Self.modeAllowsWrite(parentInfo) { return true }
            if (info.st_mode & S_IFMT) == S_IFDIR, !Self.modeAllowsWrite(info) { return true }
        } else {
            if access(parent, W_OK | X_OK) != 0 { return true }
            if (info.st_mode & S_IFMT) == S_IFDIR, access(path, W_OK | X_OK) != 0 { return true }
        }
        return parentInfo.st_mode & S_ISVTX != 0 && info.st_uid != getuid() && parentInfo.st_uid != getuid()
    }

    /// Whether this account's write permission would pass with the mode bits alone (lock flags ignored).
    static func modeAllowsWrite(_ info: stat) -> Bool {
        let uid = getuid()
        if uid == 0 { return true }
        if info.st_uid == uid { return info.st_mode & S_IWUSR != 0 }
        let groupCount = getgroups(0, nil)
        if info.st_gid == getgid() { return info.st_mode & S_IWGRP != 0 }
        if groupCount > 0 {
            var groups = [gid_t](repeating: 0, count: Int(groupCount))
            if getgroups(Int32(groupCount), &groups) > 0, groups.contains(info.st_gid) {
                return info.st_mode & S_IWGRP != 0
            }
        }
        return info.st_mode & S_IWOTH != 0
    }

    /// Plain words for a failed `trashItem`, when the pre-check saw nothing.
    static func classify(_ error: any Error) -> TrashBlock {
        let ns = error as NSError
        let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        let posix = [ns, underlying].compactMap { $0 }.first { $0.domain == NSPOSIXErrorDomain }.map { Int32($0.code) }
        switch posix {
        case ENOENT: return .gone
        case EPERM: return .needsFullDiskAccess
        case EACCES: return .needsAdministrator(helperCanHelp: false)
        case EBUSY: return .failed("It's in use. Quit the app using it, then try again.")
        case EROFS: return .failed("The disk is read-only.")
        default: break
        }
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return .gone
            case NSFileWriteVolumeReadOnlyError: return .failed("The disk is read-only.")
            default: break
            }
        }
        return .failed(ns.localizedDescription)
    }
}
