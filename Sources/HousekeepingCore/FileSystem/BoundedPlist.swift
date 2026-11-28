import Darwin
import Foundation

/// Reads a small property list without trusting the path: the file is opened read-only without following a final
/// symlink, and its type and size are checked on the open descriptor before the bytes are read from it, so the file
/// can't be swapped between the check and the read. Nil for anything but a regular file under `limit` that parses
/// as a dictionary.
enum BoundedPlist {
    static let defaultLimit = 1 << 20

    static func read(_ path: String, limit: Int = defaultLimit) -> [String: Any]? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size < limit,
              let data = try? handle.read(upToCount: limit) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}
