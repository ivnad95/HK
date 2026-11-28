import Foundation

/// Free space on the startup disk, for the read-only Shortcuts action "Free Space".
/// "Available" includes space macOS can purge on demand, like Finder (see `DiskStatus`).
public struct FreeSpaceReport: Sendable, Equatable {
    public let volumeName: String
    public let available: Int64
    public let total: Int64

    public init(volumeName: String, available: Int64, total: Int64) {
        self.volumeName = volumeName
        self.available = available
        self.total = total
    }

    /// Reads the volume holding `roots.root` (the startup disk, or the fixture's volume under HK_ROOT).
    public static func read(roots: Roots) -> FreeSpaceReport? {
        guard let disk = DiskStatus.read(roots.root) else { return nil }
        return FreeSpaceReport(volumeName: disk.name, available: disk.available, total: disk.total)
    }

    /// e.g. "142.3 GB available on Macintosh HD (of 494.4 GB)".
    public var summary: String {
        let free = ByteCountFormatter.string(fromByteCount: available, countStyle: .file)
        let size = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        return "\(free) available on \(volumeName) (of \(size))"
    }
}
