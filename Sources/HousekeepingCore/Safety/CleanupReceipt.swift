import Foundation

/// What a cleanup really did, in four honest numbers: what was selected, what moved to the Bin, what stayed behind,
/// and about how much space comes back once the Bin is emptied. Moving to the Bin frees nothing by itself, and bytes
/// shared with APFS clones or other hard links stay on disk, so `estimatedReclaimBytes` is never the moved size
/// unless nothing was shared. Pure arithmetic over a scan's items and a `TrashOutcome`: it decides nothing.
public struct CleanupReceipt: Sendable, Equatable {
    /// One selected item as the scan measured it.
    public struct Line: Sendable, Equatable {
        public let path: String
        public let bytes: Int64
        public let sharedBytes: Int64

        public init(path: String, bytes: Int64, sharedBytes: Int64 = 0) {
            self.path = path
            self.bytes = bytes
            self.sharedBytes = sharedBytes
        }

        public init(_ item: ScanItem) {
            self.init(path: item.url.path, bytes: item.allocatedSize, sharedBytes: item.sharedSize)
        }
    }

    /// Items asked for, not counting ones nested inside another selected item (they move with it).
    public let selectedCount: Int
    public let selectedBytes: Int64
    public let movedCount: Int
    /// What the move recorded (the figure History keeps).
    public let movedBytes: Int64
    /// Selected items that stayed where they were (blocked, held back, changed, failed).
    public let notMovedCount: Int
    public let notMovedBytes: Int64
    /// Part of the moved size that may stay on disk after the Bin is emptied (clones, other hard links). An upper bound.
    public let sharedBytes: Int64

    /// About what emptying the Bin gives back: the moved size minus the shared part. A best estimate, never below zero.
    public var estimatedReclaimBytes: Int64 { max(0, movedBytes - sharedBytes) }

    /// True when the result fell short of the selection, so the screen should say why before showing a big number.
    public var fellShort: Bool { notMovedCount > 0 || sharedBytes > 0 }

    public init(selected: [Line], outcome: TrashOutcome) {
        // Items inside another selected item move with it; counting both would double the selection.
        let requests = selected.map { TrashRequest(url: URL(fileURLWithPath: $0.path), allowedRoot: URL(fileURLWithPath: "/")) }
        let keptPaths = Set(TrashService.removingNested(requests).map { PathUtils.normalize($0.url.path) })
        let top = selected.filter { keptPaths.contains(PathUtils.normalize($0.path)) }
        let movedPaths = Set(outcome.moved.map { PathUtils.normalize($0.original) })

        var moved: [Line] = [], stayed: [Line] = []
        for line in top {
            if movedPaths.contains(PathUtils.normalize(line.path)) { moved.append(line) } else { stayed.append(line) }
        }
        selectedCount = top.count
        selectedBytes = top.reduce(0) { $0 + $1.bytes }
        movedCount = outcome.moved.count
        movedBytes = outcome.bytesFreed
        notMovedCount = stayed.count
        notMovedBytes = stayed.reduce(0) { $0 + $1.bytes }
        // Shared bytes can't exceed the size they belong to.
        sharedBytes = min(outcome.bytesFreed, moved.reduce(0) { $0 + min($1.sharedBytes, $1.bytes) })
    }
}
