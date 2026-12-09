import Darwin
import Foundation

/// The helper's file moves: one `renameatx_np(…, RENAME_EXCL)` between two directories opened with
/// `O_NOFOLLOW_ANY`, so no symlink can redirect a move after validation and nothing is ever overwritten.
/// Moves stay on one volume (a copy plus delete is never done). Nothing here deletes anything.
enum HelperTrashMover {
    struct Moved: Sendable, Equatable {
        let trashed: String
        let device: UInt64
        let inode: UInt64
        let volumeUUID: String?
    }

    struct Failure: Error, Sendable, Equatable {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }

    /// Moves `plan.location` into the requester's Trash under a free Finder-style name ("name 2.ext", …).
    static func moveToTrash(_ plan: HelperMovePlan, expectedType: mode_t?,
                            expectedIdentity: (device: UInt64, inode: UInt64)? = nil,
                            requester: HelperRequester) -> Result<Moved, Failure> {
        let trash: Directory
        switch openTrash(requester) {
        case .success(let directory): trash = directory
        case .failure(let failure): return .failure(failure)
        }
        defer { close(trash.fd) }
        guard let parent = Directory.open(plan.parent) else {
            return .failure(Failure("The folder holding \(plan.name) changed; nothing was moved."))
        }
        defer { close(parent.fd) }
        var item = stat()
        guard fstatat(parent.fd, plan.name, &item, AT_SYMLINK_NOFOLLOW) == 0 else {
            return .failure(Failure("\(plan.name) is no longer there."))
        }
        if let expectedType, item.st_mode & S_IFMT != expectedType {
            return .failure(Failure("\(plan.name) changed since it was checked; nothing was moved."))
        }
        if let expectedIdentity, UInt64(item.st_dev) != expectedIdentity.device || UInt64(item.st_ino) != expectedIdentity.inode {
            return .failure(Failure("\(plan.name) changed since it was checked; nothing was moved."))
        }
        guard parent.device == trash.device else {
            return .failure(Failure("\(plan.name) is on another disk than your \(TrashWording.name), so it can't be moved there."))
        }
        for candidate in candidateNames(plan.name, isFolder: item.st_mode & S_IFMT == S_IFDIR) {
            if renameatx_np(parent.fd, plan.name, trash.fd, candidate, UInt32(RENAME_EXCL)) == 0 {
                return .success(Moved(trashed: PathUtils.join(trash.path, candidate),
                                      device: UInt64(item.st_dev), inode: UInt64(item.st_ino),
                                      volumeUUID: PathUtils.persistentVolumeUUID(for: trash.path)))
            }
            if errno != EEXIST { return .failure(Failure(String(cString: strerror(errno)))) }
        }
        return .failure(Failure("Your \(TrashWording.name) already holds too many items named \(plan.name)."))
    }

    /// Moves a trashed item back, only if it is still the very item that was moved (same volume/device and inode).
    static func restore(_ plan: HelperRestorePlan, record: HelperMoveRecord, requester: HelperRequester) -> Result<Void, Failure> {
        let trash: Directory
        switch openTrash(requester) {
        case .success(let directory): trash = directory
        case .failure(let failure): return .failure(failure)
        }
        defer { close(trash.fd) }
        let trashedName = (plan.trashed as NSString).lastPathComponent
        var item = stat()
        guard fstatat(trash.fd, trashedName, &item, AT_SYMLINK_NOFOLLOW) == 0 else {
            return .failure(Failure("It's no longer in the \(TrashWording.name)."))
        }
        guard PathUtils.matchesTrashedIdentity(trashedPath: PathUtils.join(trash.path, trashedName), info: item,
                                               device: record.device, inode: record.inode, volumeUUID: record.volumeUUID) else {
            return .failure(Failure("The item in the \(TrashWording.name) isn't the one HouseKeeper moved, so it stays there."))
        }
        let destinationParent = (plan.destination as NSString).deletingLastPathComponent
        guard let parent = Directory.open(destinationParent) else {
            return .failure(Failure("The original folder changed; nothing was put back."))
        }
        defer { close(parent.fd) }
        let name = (plan.destination as NSString).lastPathComponent
        guard renameatx_np(trash.fd, trashedName, parent.fd, name, UInt32(RENAME_EXCL)) == 0 else {
            return .failure(Failure(errno == EEXIST ? "Something else is already at the original location."
                                                    : String(cString: strerror(errno))))
        }
        return .success(())
    }

    /// The requester's own `~/.Trash`: a real folder (no symlink anywhere on the way) that they own.
    private static func openTrash(_ requester: HelperRequester) -> Result<Directory, Failure> {
        let path = PathUtils.normalize(requester.trash.path)
        guard let trash = Directory.open(path) else {
            return .failure(Failure("Your \(TrashWording.name) folder can't be opened (it may be missing, or the helper may need Full Disk Access)."))
        }
        guard trash.owner == requester.uid else {
            close(trash.fd)
            return .failure(Failure("Your \(TrashWording.name) folder isn't owned by you, so nothing was moved."))
        }
        return .success(trash)
    }

    /// "name", then "name 2.ext", "name 3.ext", … (Finder's pattern). Plain folders (not app bundles) and names
    /// without an extension get "name 2": a dot in a folder name like "com.example.cache" isn't an extension.
    static func candidateNames(_ name: String, isFolder: Bool, limit: Int = 500) -> [String] {
        let usesExtension = !isFolder || HelperValidation.isApp(name)
        let ext = usesExtension ? (name as NSString).pathExtension : ""
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        return [name] + (2...limit).map { ext.isEmpty ? "\(base) \($0)" : "\(base) \($0).\(ext)" }
    }

    /// A NUL-terminated C buffer as a String.
    static func string(_ buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    struct Directory {
        let fd: Int32
        let path: String
        let device: dev_t
        let owner: uid_t

        /// Opens a directory without following a symlink in any component, and checks the kernel agrees on its path.
        static func open(_ path: String) -> Directory? {
            let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            var info = stat()
            guard fcntl(fd, F_GETPATH, &buffer) == 0, HelperTrashMover.string(buffer) == path, fstat(fd, &info) == 0 else {
                close(fd)
                return nil
            }
            return Directory(fd: fd, path: path, device: info.st_dev, owner: info.st_uid)
        }
    }
}
