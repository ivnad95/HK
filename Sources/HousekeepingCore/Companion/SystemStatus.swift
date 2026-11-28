import Darwin
import Foundation

/// Free space on the startup disk (SPEC §2.8). Read-only.
public struct DiskStatus: Sendable, Equatable {
    public let name: String
    public let total: Int64
    /// Space available for important use: free space plus what macOS can purge on demand (Finder's figure).
    public let available: Int64
    /// The plain free space (`volumeAvailableCapacity`), without purgeable space; nil when unknown.
    public let plainAvailable: Int64?

    public init(name: String, total: Int64, available: Int64, plainAvailable: Int64? = nil) {
        self.name = name
        self.total = total
        self.available = available
        self.plainAvailable = plainAvailable
    }

    public var used: Int64 { max(0, total - available) }
    public var usedFraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }

    /// What `available` counts beyond the plain free space: space macOS frees automatically when it's needed
    /// (local snapshots, caches it manages). 0 when unknown.
    public var purgeable: Int64 { plainAvailable.map { max(0, available - $0) } ?? 0 }

    /// Capacity of the volume holding `url`, using `volumeAvailableCapacityForImportantUsage`.
    ///
    /// Always through a fresh `URL`: URL objects cache resource values, and a reused one (such as `roots.root`)
    /// kept answering with the first reading for the life of the app, so the free space "never changed".
    public static func read(_ url: URL) -> DiskStatus? {
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                         .volumeAvailableCapacityKey, .volumeLocalizedNameKey]
        do {
            let values = try fresh.resourceValues(forKeys: keys)
            guard let total = values.volumeTotalCapacity else { return nil }
            let plain = values.volumeAvailableCapacity.map(Int64.init)
            let available = preferredAvailable(important: values.volumeAvailableCapacityForImportantUsage, plain: plain)
            return DiskStatus(name: values.volumeLocalizedName ?? url.lastPathComponent,
                              total: Int64(total), available: available ?? 0, plainAvailable: plain)
        } catch {
            coreLog.notice("disk status unavailable for \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// "Important usage" includes purgeable space but reads 0 on some volumes (seen on external APFS
    /// volumes); fall back to the plain free space then.
    public static func preferredAvailable(important: Int64?, plain: Int64?) -> Int64? {
        if let important, important > 0 { return important }
        return plain ?? important
    }
}

/// The kernel's memory pressure level (`kern.memorystatus_vm_pressure_level`), as Activity Monitor shows it.
public enum MemoryPressure: Int, Sendable, Codable, Comparable, CaseIterable {
    case unknown = 0, normal = 1, warning = 2, critical = 4

    /// The sysctl reports the dispatch levels: 1 normal, 2 warning, 4 critical.
    public init(sysctlValue: Int32) {
        self = MemoryPressure(rawValue: Int(sysctlValue)) ?? .unknown
    }

    public static func < (lhs: MemoryPressure, rhs: MemoryPressure) -> Bool { lhs.rawValue < rhs.rawValue }

    public static func read() -> MemoryPressure {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0) == 0 else {
            coreLog.error("memory pressure sysctl failed: \(String(cString: strerror(errno)), privacy: .public)")
            return .unknown
        }
        return MemoryPressure(sysctlValue: value)
    }

    public var title: String {
        switch self {
        case .unknown: "Unknown"
        case .normal: "Normal"
        case .warning: "Elevated"
        case .critical: "Critical"
        }
    }

    /// 0…3, for a three-step gauge.
    public var step: Int {
        switch self {
        case .unknown: 0
        case .normal: 1
        case .warning: 2
        case .critical: 3
        }
    }
}

/// What's waiting in the Trash. Measuring is read-only (`FileWalker`).
public struct TrashStatus: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case measured
        /// macOS protects the Trash; reading it needs Full Disk Access.
        case needsFullDiskAccess
        case unavailable(String)
    }

    public let state: State
    public let bytes: Int64
    /// Top-level items (what Finder shows in the Trash window).
    public let items: Int

    public init(state: State, bytes: Int64 = 0, items: Int = 0) {
        self.state = state
        self.bytes = bytes
        self.items = items
    }

    public var isMeasured: Bool { state == .measured }

    /// Finder bookkeeping files that aren't "in the Trash" from the user's point of view.
    static let ignoredNames: Set<String> = [".DS_Store", ".localized"]

    public static func measure(_ folder: URL) -> TrashStatus {
        switch DirectoryListing.list(folder) {
        case .failure(let error) where error.code == .ENOENT:
            return TrashStatus(state: .measured)
        case .failure(let error) where PathUtils.isPermissionError(error.code.rawValue):
            return TrashStatus(state: .needsFullDiskAccess)
        case .failure(let error):
            coreLog.error("can't read the Trash: \(error.localizedDescription, privacy: .public)")
            return TrashStatus(state: .unavailable(error.localizedDescription))
        case .success(let entries):
            let visible = entries.filter { !ignoredNames.contains($0.name) }
            let totals = FileWalker().measure(visible.map(\.url))
            return TrashStatus(state: .measured, bytes: totals.reduce(0) { $0 + $1.allocated }, items: visible.count)
        }
    }
}

/// One reading of everything the companion shows.
public struct CompanionStatus: Sendable, Equatable {
    public var disk: DiskStatus?
    public var memory: MemoryPressure
    public var trash: TrashStatus?
    public var drives: [ExternalDrive]
    public var takenAt: Date

    public init(disk: DiskStatus?, memory: MemoryPressure, trash: TrashStatus?, drives: [ExternalDrive], takenAt: Date) {
        self.disk = disk
        self.memory = memory
        self.trash = trash
        self.drives = drives
        self.takenAt = takenAt
    }
}

/// Reads the companion's status. Every path comes from `Roots`, so HK_ROOT fixtures work.
public struct CompanionStatusReader: Sendable {
    public let roots: Roots

    public init(roots: Roots) { self.roots = roots }

    public var trashFolder: URL { roots.home(".Trash") }

    public func disk() -> DiskStatus? { DiskStatus.read(roots.root) }
    public func trash() -> TrashStatus { TrashStatus.measure(trashFolder) }
    public func drives() -> [ExternalDrive] { ExternalDrives.list(roots: roots) }

    /// Disk, memory and drives are cheap; the Trash is walked only when `includeTrash` is set.
    public func read(includeTrash: Bool, previousTrash: TrashStatus? = nil, now: Date = Date()) -> CompanionStatus {
        CompanionStatus(disk: disk(), memory: .read(), trash: includeTrash ? trash() : previousTrash,
                        drives: drives(), takenAt: now)
    }
}
