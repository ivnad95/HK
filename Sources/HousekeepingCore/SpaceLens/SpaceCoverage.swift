import Darwin
import Foundation

/// Read-only accounting of what a Space Lens scan measured, what it could not read or skipped,
/// and how those bytes relate to the host volume's capacity.
public struct SpaceCoverage: Sendable, Equatable {
    public enum CoverageState: String, Sendable, Equatable {
        case complete
        case partial
        case permissionDenied
        case volumeDisconnected
        case stale
    }

    public static let unavailableText = "Unavailable"

    // MARK: Scope & state

    public let targetKind: SpaceTarget.Kind
    public let targetName: String
    public let targetPath: String
    public let state: CoverageState
    public let isComplete: Bool
    public let wasStopped: Bool
    public let rootError: Int32
    public let isRootPermissionDenied: Bool
    public let unreadableFolders: Int
    public let privacyDeniedFolders: Int
    public let isStale: Bool
    public let isVolumeDisconnected: Bool

    // MARK: Measured scan figures

    /// Allocated bytes inside the scanned tree; hard-linked files are counted once.
    public let measuredBytes: Int64
    public let measuredFiles: Int
    public let measuredDirectories: Int
    public let hardLinkDuplicatesSkipped: Int
    public let datalessSkipped: Int
    public let excludedPaths: [String]
    public let otherVolumesSkipped: Int

    // MARK: Volume accounting (nil when unavailable or volume disconnected)

    public let volumeName: String?
    public let totalBytes: Int64?
    /// Finder-available space (includes purgeable space when reported; never added on top of plain free).
    public let availableBytes: Int64?
    public let plainFreeBytes: Int64?
    /// Purgeable space (`available - plain`), nil when distinct comparable figures are unavailable.
    public let purgeableBytes: Int64?
    public let usedBytes: Int64?
    /// Used space outside the scanned scope (other folders, other APFS volumes, snapshots). Not reclaimable by itself.
    public let outsideScopeBytes: Int64?

    public init(
        tree: SpaceTree,
        target: SpaceTarget?,
        usage: VolumeUsage?,
        diskStatus: DiskStatus? = nil,
        isStale: Bool = false,
        isVolumeDisconnected: Bool = false
    ) {
        let stats = tree.stats
        let inferredKind: SpaceTarget.Kind = tree.rootURL.path == "/" ? .startupDisk : .folder
        self.targetKind = target?.kind ?? inferredKind
        self.targetName = target?.name ?? tree.root.name
        self.targetPath = target?.url.path ?? tree.rootURL.path

        self.wasStopped = stats.wasStopped
        self.rootError = stats.rootError
        self.isRootPermissionDenied = stats.rootError == EPERM || stats.rootError == EACCES
        self.unreadableFolders = stats.unreadable
        self.privacyDeniedFolders = stats.privacyDenied
        self.isStale = isStale
        self.isVolumeDisconnected = isVolumeDisconnected

        if isVolumeDisconnected {
            self.state = .volumeDisconnected
        } else if stats.rootError == EPERM || stats.rootError == EACCES {
            self.state = .permissionDenied
        } else if stats.wasStopped {
            self.state = .partial
        } else if stats.unreadable > 0 || stats.privacyDenied > 0 || stats.rootError != 0 {
            self.state = .permissionDenied
        } else if isStale {
            self.state = .stale
        } else {
            self.state = .complete
        }

        self.isComplete = !isVolumeDisconnected
            && !isStale
            && !stats.wasStopped
            && stats.rootError == 0
            && stats.unreadable == 0

        self.measuredBytes = tree.root.size
        self.measuredFiles = stats.files
        self.measuredDirectories = stats.directories
        self.hardLinkDuplicatesSkipped = stats.hardLinkDuplicates
        self.datalessSkipped = stats.datalessSkipped
        self.excludedPaths = stats.excludedPaths
        self.otherVolumesSkipped = stats.otherVolumesSkipped

        if isVolumeDisconnected {
            self.volumeName = nil
            self.totalBytes = nil
            self.availableBytes = nil
            self.plainFreeBytes = nil
            self.purgeableBytes = nil
            self.usedBytes = nil
            self.outsideScopeBytes = nil
        } else if let diskStatus {
            self.volumeName = diskStatus.name
            self.totalBytes = diskStatus.total
            self.availableBytes = diskStatus.available
            self.plainFreeBytes = diskStatus.plainAvailable
            self.purgeableBytes = diskStatus.available > 0
                ? diskStatus.plainAvailable.map { max(0, diskStatus.available - $0) }
                : nil
            self.usedBytes = diskStatus.used
            self.outsideScopeBytes = max(0, diskStatus.used - tree.root.size)
        } else if let usage {
            self.volumeName = usage.name
            self.totalBytes = usage.total
            self.availableBytes = usage.available
            self.plainFreeBytes = usage.plainAvailable
            self.purgeableBytes = usage.purgeable
            self.usedBytes = usage.used
            self.outsideScopeBytes = max(0, usage.used - tree.root.size)
        } else {
            self.volumeName = nil
            self.totalBytes = nil
            self.availableBytes = nil
            self.plainFreeBytes = nil
            self.purgeableBytes = nil
            self.usedBytes = nil
            self.outsideScopeBytes = nil
        }
    }

    public var hasVolumeAccounting: Bool { totalBytes != nil && availableBytes != nil }

    public var scopeLabel: String {
        switch targetKind {
        case .home: "Home folder"
        case .startupDisk: "Startup disk"
        case .volume: "External volume"
        case .folder: "Chosen folder"
        }
    }

    public var statusTitle: String {
        switch state {
        case .complete: "Complete scan"
        case .partial: "Partial scan (stopped early)"
        case .permissionDenied:
            isRootPermissionDenied ? "Permission denied" : "Partial scan (protected folders)"
        case .volumeDisconnected: "Volume disconnected"
        case .stale: "Scan may be outdated"
        }
    }

    public var statusDetail: String {
        switch state {
        case .complete:
            return "All reachable files in this scope were measured (hard links counted once)."
        case .partial:
            return "Stopped before finishing; unread folders report 0 B and aren't included."
        case .permissionDenied:
            if isRootPermissionDenied {
                return "macOS denied access to this folder. Grant Full Disk Access or pick another folder."
            }
            return "\(unreadableFolders.formatted()) unreadable \(unreadableFolders == 1 ? "folder" : "folders") skipped; their sizes aren't included."
        case .volumeDisconnected:
            return "The scanned volume was unmounted. Reconnect it and run a new scan for current figures."
        case .stale:
            return "Files or free space changed since this scan ran. Scan again to refresh."
        }
    }
}
