import Foundation

/// Notices when free space has moved by at least `threshold` (50 MB) since the last change it reported, so the
/// views can briefly show "+1.2 GB" or "−300 MB". Small drifts add up against the same baseline until they count.
public struct DiskSpaceChangeTracker: Sendable, Equatable {
    public static let defaultThreshold: Int64 = 50_000_000

    public let threshold: Int64
    /// Free space when the last change was reported (or at the first reading).
    public private(set) var baseline: Int64?
    /// The volume the baseline belongs to; another volume starts over instead of reporting a jump.
    private var volume: String?

    public init(threshold: Int64 = defaultThreshold) {
        self.threshold = max(1, threshold)
    }

    /// The change to show for this reading (positive: more free space), or nil. A missing reading changes nothing.
    public mutating func record(_ disk: DiskStatus?) -> Int64? {
        guard let disk else { return nil }
        let key = "\(disk.name)|\(disk.total)"
        guard key == volume, let baseline else {
            volume = key
            baseline = disk.available
            return nil
        }
        let delta = disk.available - baseline
        guard delta.magnitude >= threshold.magnitude else { return nil }
        self.baseline = disk.available
        return delta
    }
}
