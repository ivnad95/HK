import Darwin
import Foundation

/// A direct child of a directory, read in one bulk call (no recursion).
public struct ListedEntry: Sendable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let isDataless: Bool
    public let modified: Date
    /// Allocated size for files; 0 for directories (measure them with `FileWalker`).
    public let allocatedSize: Int64
    public let logicalSize: Int64
}

public enum DirectoryListing {
    /// Lists the direct children of `url` without following symlinks.
    /// Errors are returned as POSIX codes: ENOENT (missing), EACCES/EPERM (needs permission).
    public static func list(_ url: URL) -> Result<[ListedEntry], POSIXError> {
        guard let path = PathUtils.location(url.path) else { return .failure(POSIXError(.ENOENT)) }
        let fd = openDirectoryNoFollow(path)
        guard fd >= 0 else { return .failure(POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)) }
        defer { close(fd) }
        disableDatalessMaterialization()
        var entries: [ListedEntry] = []
        let base = URL(fileURLWithPath: url.path, isDirectory: true)
        let status = BulkReader().forEachEntry(directoryFD: fd) { entry in
            guard entry.error == 0 else { return }
            let name = entry.name
            entries.append(ListedEntry(
                url: base.appendingPathComponent(name, isDirectory: entry.isDirectory),
                name: name,
                isDirectory: entry.isDirectory,
                isSymlink: entry.isSymlink,
                isDataless: entry.isDataless,
                modified: Date(timeIntervalSince1970: TimeInterval(entry.modified)),
                allocatedSize: entry.isDirectory ? 0 : entry.allocatedSize,
                logicalSize: entry.isDirectory ? 0 : entry.logicalSize
            ))
        }
        if status != 0 { return .failure(POSIXError(POSIXErrorCode(rawValue: status) ?? .EIO)) }
        return .success(entries)
    }

    /// Children of `url` with measured sizes, largest first. Used when expanding a review row.
    public static func measuredChildren(of url: URL, limit: Int = 300) -> [ListedEntry] {
        guard case .success(let entries) = list(url) else { return [] }
        let totals = FileWalker().measure(entries.map(\.url))
        let measured = zip(entries, totals).map { entry, total in
            ListedEntry(url: entry.url, name: entry.name, isDirectory: entry.isDirectory, isSymlink: entry.isSymlink,
                        isDataless: entry.isDataless, modified: entry.modified,
                        allocatedSize: total.allocated, logicalSize: total.logical)
        }
        return Array(measured.sorted { $0.allocatedSize > $1.allocatedSize }.prefix(limit))
    }
}
