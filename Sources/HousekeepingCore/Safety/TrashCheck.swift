import Darwin
import Foundation

/// `membership.h` is not part of the Darwin Swift overlay. ACL entries identify users and groups by UUID.
@_silgen_name("mbr_uuid_to_id")
private func mbr_uuid_to_id(_ uuid: UnsafeRawPointer, _ uidOrGid: UnsafeMutablePointer<UInt32>,
                            _ idType: UnsafeMutablePointer<Int32>) -> Int32

/// M18: why an item can't go to the Trash, in plain words with the next step. Found before moving (the confirm
/// sheet lists them) and again when a move fails, so the summary says what to do rather than a raw error.
public enum TrashBlock: Sendable, Equatable {
    case gone
    case locked
    /// This account owns the item or its folder, but the owner write bit is missing. Restoring `u+w` (and
    /// execute on a folder) lets the move proceed.
    case needsOwnerWrite
    case protectedByMacOS
    /// This account can't move it. `helperCanHelp`: Housekeeper's helper may move it here once it's on.
    case needsAdministrator(helperCanHelp: Bool)
    case needsFullDiskAccess
    case inUse
    case guarded(String)
    case failed(String)

    public var reason: String {
        switch self {
        case .gone: "It's no longer there."
        case .locked: "It's locked. Use Unlock and move, or unlock it in Finder's Get Info window, then try again."
        case .needsOwnerWrite: "This account owns it, but write access is off. Restore access and move, then try again."
        case .protectedByMacOS: "macOS protects it, so it can't be moved."
        case .needsAdministrator(let helperCanHelp):
            helperCanHelp ? "It belongs to the system. Turn on HouseKeeper's helper in Settings to move it."
                          : "It belongs to the system or another account, so this account can't move it."
        case .needsFullDiskAccess: "macOS blocked access. Allow HouseKeeper in Full Disk Access, then try again."
        case .inUse: "It's in use. Quit the app using it, then try again."
        case .guarded(let message), .failed(let message): message
        }
    }

    /// The confirm sheet and summary group leftovers by this next step.
    public var nextStep: String {
        switch self {
        case .locked: "Unlock"
        case .needsOwnerWrite: "Restore access"
        case .needsFullDiskAccess: "Full Disk Access"
        case .needsAdministrator(true): "Helper"
        case .needsAdministrator(false): "Administrator"
        case .inUse: "In use"
        case .protectedByMacOS, .guarded: "Protected"
        case .gone: "Gone"
        case .failed: "Couldn't move"
        }
    }
}

extension TrashService {
    /// Read-only: what would stop this item from moving, or nil if no known blocker was found.
    /// The selection preview is cheap; the confirmation checks descendants on its worker. The move revalidates again.
    public func blocker(for url: URL, within allowedRoot: URL, module: ModuleID,
                        unlockingLocked: Bool = false, restoringAccess: Bool = false,
                        checkDescendants: Bool = false) -> TrashBlock? {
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
        if let block = Self.flagBlock(location.path, unlockingLocked: unlockingLocked, checkDescendants: checkDescendants) {
            return block
        }
        var disk = statfs()
        if statfs(location.path, &disk) == 0, disk.f_flags & UInt32(MNT_RDONLY) != 0 {
            return .failed("The disk is read-only.")
        }
        let helperMayMove = Self.helperModules.contains(module)
            && HelperAllowList.root(for: allowedRoot.path, roots: pathGuard.roots) != nil
            && HelperAllowList.needsPrivilege(location.path)
        // The already-authorised helper validates its own allowed roots and descendants when it acts.
        if helperMayMove { return helper.current == nil ? .needsAdministrator(helperCanHelp: true) : nil }
        if Self.cannotMove(location.path, ignoringUserLocks: unlockingLocked || restoringAccess) {
            if Self.ownerCanRestoreAccess(location.path) {
                if !restoringAccess { return .needsOwnerWrite }
            } else if Self.ownedButAccessDenied(location.path) {
                return .failed(Self.ownedAccessDeniedReason)
            } else {
                return .needsAdministrator(helperCanHelp: false)
            }
        }
        // A confirmed restore checks mode bits, not `access`. An access-control denial still blocks the move.
        if restoringAccess, Self.ownedButAccessDenied(location.path) {
            return .failed(Self.ownedAccessDeniedReason)
        }
        if checkDescendants {
            // A restore the user already confirmed is applied at move time, then descendants are checked again.
            // The read-only pre-check cannot walk a folder that still has no owner read bit.
            let inspectLater = restoringAccess && !Self.canInspect(location.path) && Self.ownerCanRestoreAccess(location.path)
            if !inspectLater {
                do { _ = try pathGuard.validate(url, within: allowedRoot, checkDescendants: true) }
                catch {
                    if case .notFound = error { return .gone }
                    return .guarded(error.description)
                }
            }
        }
        return nil
    }

    /// Flags that make a move fail: on the item, or on its folder. With `unlockingLocked`, the user-settable lock
    /// flags are ignored (the move clears them itself first); system-level immutable flags still block.
    /// With `checkDescendants`, a nested user lock inside a folder is reported too.
    static func flagBlock(_ path: String, unlockingLocked: Bool = false, checkDescendants: Bool = false) -> TrashBlock? {
        if let block = flagBlockOnItem(path, unlockingLocked: unlockingLocked) { return block }
        var parent = stat()
        if stat((path as NSString).deletingLastPathComponent, &parent) == 0 {
            let userLocks = UInt32(UF_IMMUTABLE | UF_APPEND)
            let systemLocks = UInt32(SF_IMMUTABLE | SF_APPEND)
            let locks = userLocks | systemLocks
            if parent.st_flags & locks != 0 {
                if !(unlockingLocked && parent.st_flags & systemLocks == 0 && parent.st_uid == getuid()) { return .locked }
            }
        }
        if checkDescendants, let block = nestedLockBlock(path, unlockingLocked: unlockingLocked) { return block }
        return nil
    }

    private static func flagBlockOnItem(_ path: String, unlockingLocked: Bool) -> TrashBlock? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT ? .gone : nil }
        return flagBlockOnStat(info, unlockingLocked: unlockingLocked)
    }

    private static func flagBlockOnStat(_ info: stat, unlockingLocked: Bool) -> TrashBlock? {
        let userLocks = UInt32(UF_IMMUTABLE | UF_APPEND)
        let systemLocks = UInt32(SF_IMMUTABLE | SF_APPEND)
        let locks = userLocks | systemLocks
        if info.st_flags & UInt32(SF_RESTRICTED | SF_NOUNLINK) != 0 { return .protectedByMacOS }
        if info.st_flags & locks != 0 {
            // Only locks this account can clear itself are ignored: an item owned by someone else keeps .locked.
            if !(unlockingLocked && info.st_flags & systemLocks == 0 && info.st_uid == getuid()) { return .locked }
        }
        return nil
    }

    /// A folder whose own flags are clear can still fail to move when a child is locked.
    private static func nestedLockBlock(_ path: String, unlockingLocked: Bool) -> TrashBlock? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        func walk(_ folder: String, depth: Int) -> TrashBlock? {
            guard depth < 64, let dir = opendir(folder) else { return nil }
            defer { closedir(dir) }
            while let entry = readdir(dir) {
                let name = withUnsafePointer(to: entry.pointee.d_name) { pointer in
                    pointer.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                let child = PathUtils.join(folder, name)
                var childInfo = stat()
                guard lstat(child, &childInfo) == 0 else { continue }
                if childInfo.st_mode & S_IFMT == S_IFLNK { continue }
                if let block = flagBlockOnStat(childInfo, unlockingLocked: unlockingLocked) { return block }
                if childInfo.st_mode & S_IFMT == S_IFDIR, let block = walk(child, depth: depth + 1) { return block }
            }
            return nil
        }
        return walk(path, depth: 0)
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

    /// True when this account owns every path whose missing write bit is blocking the move, so restoring owner
    /// access is enough. Other accounts, sticky folders owned by someone else, and system flags stay blocked.
    static func ownerCanRestoreAccess(_ path: String) -> Bool {
        var info = stat(), parentInfo = stat()
        let parent = (path as NSString).deletingLastPathComponent
        guard lstat(path, &info) == 0, stat(parent, &parentInfo) == 0 else { return false }
        if parentInfo.st_mode & S_ISVTX != 0 && info.st_uid != getuid() && parentInfo.st_uid != getuid() {
            return false
        }
        if !modeAllowsWrite(parentInfo) || access(parent, W_OK | X_OK) != 0 {
            guard parentInfo.st_uid == getuid() else { return false }
        }
        if (info.st_mode & S_IFMT) == S_IFDIR, !modeAllowsWrite(info) || access(path, W_OK | X_OK) != 0 {
            guard info.st_uid == getuid() else { return false }
        }
        // chmod can add owner write and execute. It cannot lift an access-control denial.
        if restoreCannotFixAccess(parent) { return false }
        if (info.st_mode & S_IFMT) == S_IFDIR, restoreCannotFixAccess(path) { return false }
        // A folder needs owner execute as well as write. Mode 0644 is writable but cannot be entered.
        if parentInfo.st_uid == getuid(), parentInfo.st_mode & S_IXUSR == 0 { return true }
        if (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == getuid(), info.st_mode & S_IXUSR == 0 { return true }
        return cannotMove(path, ignoringUserLocks: true)
    }

    /// True when this account owns the item or its folder, but the kernel still refuses the move after mode bits
    /// are taken into account. An access-control entry can deny a move that chmod cannot fix.
    static func ownedButAccessDenied(_ path: String) -> Bool {
        var info = stat(), parentInfo = stat()
        let parent = (path as NSString).deletingLastPathComponent
        guard lstat(path, &info) == 0, stat(parent, &parentInfo) == 0 else { return false }
        let ownsItem = info.st_uid == getuid()
        let ownsParent = parentInfo.st_uid == getuid()
        guard ownsItem || ownsParent else { return false }
        // Check denials chmod cannot lift before treating a missing execute bit as restorable.
        if ownsParent, restoreCannotFixAccess(parent) { return true }
        if ownsItem, (info.st_mode & S_IFMT) == S_IFDIR, restoreCannotFixAccess(path) { return true }
        // Missing owner execute is restored by chmod, so it is not an ACL denial.
        if ownsParent, parentInfo.st_mode & S_IXUSR == 0 { return false }
        if ownsItem, (info.st_mode & S_IFMT) == S_IFDIR, info.st_mode & S_IXUSR == 0 { return false }
        if access(parent, W_OK | X_OK) != 0, modeAllowsWrite(parentInfo), ownsParent { return true }
        if (info.st_mode & S_IFMT) == S_IFDIR, access(path, W_OK | X_OK) != 0, modeAllowsWrite(info), ownsItem {
            return true
        }
        return false
    }

    static let ownedAccessDeniedReason =
        "This account owns it, but access is still denied. Restoring write permission won't move it."

    /// True when restoring owner mode bits would still leave write or search denied.
    /// A missing execute bit alone is restorable; an access-control denial is not.
    /// Lock flags also make `access` fail, so this reads the ACL rather than treating every denial as one.
    static func restoreCannotFixAccess(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        let directory = (info.st_mode & S_IFMT) == S_IFDIR
        if aclDecides(path, ACL_ADD_FILE) == false { return true }
        if directory, aclDecides(path, ACL_SEARCH) == false { return true }
        return false
    }

    /// First matching allow or deny for this account, or nil when the ACL does not decide the permission.
    /// `false` means denied. Inherit-only entries are ignored.
    private static func aclDecides(_ path: String, _ permission: acl_perm_t) -> Bool? {
        guard let acl = path.withCString({ acl_get_file($0, ACL_TYPE_EXTENDED) }) else { return nil }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        let groups = currentGroups()
        var entry: acl_entry_t?
        var entryID = ACL_FIRST_ENTRY.rawValue
        while acl_get_entry(acl, entryID, &entry) == 0, let entry {
            entryID = ACL_NEXT_ENTRY.rawValue
            var flags: acl_flagset_t?
            if acl_get_flagset_np(UnsafeMutableRawPointer(entry), &flags) == 0, let flags,
               acl_get_flag_np(flags, ACL_ENTRY_ONLY_INHERIT) == 1 {
                continue
            }
            guard aclEntryAppliesToThisAccount(entry, groups: groups) else { continue }
            var permset: acl_permset_t?
            guard acl_get_permset(entry, &permset) == 0, let permset, acl_get_perm_np(permset, permission) == 1 else {
                continue
            }
            var tag = ACL_UNDEFINED_TAG
            guard acl_get_tag_type(entry, &tag) == 0 else { continue }
            if tag == ACL_EXTENDED_DENY { return false }
            if tag == ACL_EXTENDED_ALLOW { return true }
        }
        return nil
    }

    private static func aclEntryAppliesToThisAccount(_ entry: acl_entry_t, groups: Set<gid_t>) -> Bool {
        guard let qualifier = acl_get_qualifier(entry) else { return false }
        defer { acl_free(qualifier) }
        var identity: UInt32 = 0
        var idType: Int32 = 0
        guard mbr_uuid_to_id(UnsafeRawPointer(qualifier), &identity, &idType) == 0 else { return false }
        if idType == 0 { return identity == getuid() } // ID_TYPE_UID
        if idType == 1 { return groups.contains(identity) } // ID_TYPE_GID, including everyone
        return false
    }

    private static func currentGroups() -> Set<gid_t> {
        var groups: Set<gid_t> = [getgid(), getegid()]
        let count = getgroups(0, nil)
        guard count > 0 else { return groups }
        var list = [gid_t](repeating: 0, count: Int(count))
        if getgroups(count, &list) > 0 { groups.formUnion(list) }
        return groups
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
        case EBUSY: return .inUse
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

    static func isBusy(_ error: any Error) -> Bool {
        classify(error) == .inUse
    }
}
