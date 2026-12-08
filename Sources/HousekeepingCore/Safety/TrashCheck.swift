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
        case .locked: "It's locked. Unlock it in Finder's Get Info window, then try again."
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
    /// Read-only: what would stop this item from moving, or nil if it should move. Cheap (no folder walk), so the
    /// confirm sheet can run it for every item; `moveToTrash` still checks everything again when it acts.
    public func blocker(for url: URL, within allowedRoot: URL, module: ModuleID) -> TrashBlock? {
        let location: URL
        do { location = try pathGuard.validate(url, within: allowedRoot, checkDescendants: false) } catch {
            if case .notFound = error { return .gone }
            return .guarded(error.description)
        }
        if let block = Self.flagBlock(location.path) { return block }
        let helperMayMove = Self.helperModules.contains(module)
            && HelperAllowList.root(for: allowedRoot.path, roots: pathGuard.roots) != nil
            && HelperAllowList.needsPrivilege(location.path)
        if helperMayMove { return helper.current == nil ? .needsAdministrator(helperCanHelp: true) : nil }
        return Self.cannotMove(location.path) ? .needsAdministrator(helperCanHelp: false) : nil
    }

    /// Flags that make a move fail: on the item, or on its folder.
    static func flagBlock(_ path: String) -> TrashBlock? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT ? .gone : nil }
        let locks = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND)
        if info.st_flags & UInt32(SF_RESTRICTED | SF_NOUNLINK) != 0 { return .protectedByMacOS }
        if info.st_flags & locks != 0 { return .locked }
        var parent = stat()
        if stat((path as NSString).deletingLastPathComponent, &parent) == 0, parent.st_flags & locks != 0 { return .locked }
        return nil
    }

    /// Certain failures only: the folder isn't writable; a folder can't be moved without write access to itself (its
    /// ".." entry changes); or the folder is sticky and someone else owns both it and the item.
    static func cannotMove(_ path: String) -> Bool {
        var info = stat(), parentInfo = stat()
        let parent = (path as NSString).deletingLastPathComponent
        guard lstat(path, &info) == 0, stat(parent, &parentInfo) == 0 else { return false }
        if access(parent, W_OK) != 0 { return true }
        if (info.st_mode & S_IFMT) == S_IFDIR, access(path, W_OK) != 0 { return true }
        return parentInfo.st_mode & S_ISVTX != 0 && info.st_uid != getuid() && parentInfo.st_uid != getuid()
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
