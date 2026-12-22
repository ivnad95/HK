import Darwin
import Foundation

/// Raw page counts from `host_statistics64(HOST_VM_INFO64)`.
public struct VMPageCounts: Sendable, Equatable {
    public var free: UInt64 = 0
    public var active: UInt64 = 0
    public var inactive: UInt64 = 0
    public var speculative: UInt64 = 0
    public var wired: UInt64 = 0
    /// Pages the compressor occupies (what "Compressed" shows).
    public var compressor: UInt64 = 0
    public var purgeable: UInt64 = 0
    /// File-backed pages (a cache macOS can drop at once).
    public var external: UInt64 = 0
    /// Anonymous pages (app data).
    public var `internal`: UInt64 = 0

    public init() {}

    public init(_ stats: vm_statistics64) {
        free = UInt64(stats.free_count)
        active = UInt64(stats.active_count)
        inactive = UInt64(stats.inactive_count)
        speculative = UInt64(stats.speculative_count)
        wired = UInt64(stats.wire_count)
        compressor = UInt64(stats.compressor_page_count)
        purgeable = UInt64(stats.purgeable_count)
        external = UInt64(stats.external_page_count)
        `internal` = UInt64(stats.internal_page_count)
    }
}

/// How the Mac's memory is used right now, in bytes (the split Activity Monitor uses).
/// - app: anonymous memory of apps (internal − purgeable)
/// - wired: kernel memory that can't be paged or compressed
/// - compressed: memory the compressor holds
/// - cached: file-backed and purgeable memory, which macOS hands back the moment it's needed
/// `used` = app + wired + compressed, never more than installed memory.
public struct MemoryFigures: Sendable, Equatable {
    public let physical: UInt64
    public let app: UInt64
    public let wired: UInt64
    public let compressed: UInt64
    public let cached: UInt64
    public let swapUsed: UInt64

    public init(physical: UInt64, app: UInt64, wired: UInt64, compressed: UInt64, cached: UInt64, swapUsed: UInt64 = 0) {
        self.physical = physical
        self.app = app
        self.wired = wired
        self.compressed = compressed
        self.cached = cached
        self.swapUsed = swapUsed
    }

    public init(counts: VMPageCounts, pageSize: UInt64, physical: UInt64, swapUsed: UInt64 = 0) {
        let appPages = counts.internal > counts.purgeable ? counts.internal - counts.purgeable : 0
        func bytes(_ pages: UInt64) -> UInt64 {
            let (product, overflow) = pages.multipliedReportingOverflow(by: pageSize)
            return overflow ? physical : min(product, physical)
        }
        self.init(physical: physical, app: bytes(appPages), wired: bytes(counts.wired), compressed: bytes(counts.compressor),
                  cached: bytes(counts.external.addingReportingOverflow(counts.purgeable).partialValue), swapUsed: swapUsed)
    }

    public var used: UInt64 { min(physical, app + wired + compressed) }
    /// What's left after used and cached memory (never negative).
    public var free: UInt64 {
        let taken = used + cached
        return physical > taken ? physical - taken : 0
    }
    public var usedFraction: Double { physical > 0 ? Double(used) / Double(physical) : 0 }

    private static let host = mach_host_self()

    /// Reads the current figures. Nil (logged) when the kernel call fails.
    public static func read() -> MemoryFigures? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            coreLog.error("host_statistics64 failed: \(result)")
            return nil
        }
        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            coreLog.error("host_page_size failed")
            return nil
        }
        return MemoryFigures(counts: VMPageCounts(stats), pageSize: UInt64(pageSize),
                             physical: ProcessInfo.processInfo.physicalMemory, swapUsed: swapInUse())
    }

    /// `vm.swapusage`; 0 when unavailable.
    static func swapInUse() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return 0 }
        return usage.xsu_used
    }
}

/// A running app as `NSWorkspace` reports it (Core stays free of AppKit).
public struct RunningAppInfo: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case regular, accessory, prohibited }

    public let pid: Int32
    public let bundleID: String?
    public let name: String
    public let kind: Kind
    public let isTerminated: Bool
    /// When the app started, if macOS says (Quick Actions: apps launched recently aren't idle).
    public let launchDate: Date?

    public init(pid: Int32, bundleID: String?, name: String, kind: Kind, isTerminated: Bool = false, launchDate: Date? = nil) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
        self.kind = kind
        self.isTerminated = isTerminated
        self.launchDate = launchDate
    }
}

/// An app and the memory it holds (its own process plus the helper processes it started).
public struct MemoryApp: Sendable, Equatable, Identifiable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let bundleID: String?
    public let name: String
    public let footprint: UInt64

    public init(pid: Int32, bundleID: String?, name: String, footprint: UInt64) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
        self.footprint = footprint
    }
}

/// M26 (P14): what one process walk measures per root app (its helper processes included), all from `rusage_info_v4`.
public struct AppUsage: Sendable, Equatable {
    /// Physical footprint in bytes (Activity Monitor's Memory column).
    public var footprint: UInt64 = 0
    /// User plus system CPU time in nanoseconds (`AppCPU.percents`).
    public var cpuTime: UInt64 = 0
    /// Bytes read plus written (`AppDiskIO.rates`).
    public var diskBytes: UInt64 = 0
    /// Nanojoules billed (`AppEnergy.watts`).
    public var energy: UInt64 = 0

    public init() {}

    init(_ usage: rusage_info_v4) {
        footprint = usage.ri_phys_footprint
        cpuTime = AppCPU.nanoseconds(usage)
        diskBytes = AppDiskIO.bytes(usage)
        energy = AppEnergy.nanojoules(usage)
    }

    mutating func add(_ other: AppUsage) {
        footprint &+= other.footprint
        cpuTime &+= other.cpuTime
        diskBytes &+= other.diskBytes
        energy &+= other.energy
    }
}

/// Picks the apps worth offering to quit: regular (Dock) apps only, never Housekeeper or Finder.
public enum MemoryApps {
    /// Finder relaunches itself and holds the desktop; quitting it isn't "freeing memory".
    public static let excludedBundleIDs: Set<String> = ["com.apple.finder", AppIdentity.defaultBundleID]

    public static func top(_ apps: [RunningAppInfo], footprints: [Int32: UInt64], ownBundleID: String?,
                           ownPID: Int32, limit: Int) -> [MemoryApp] {
        var excluded = excludedBundleIDs
        if let ownBundleID { excluded.insert(ownBundleID) }
        let picked = apps.compactMap { app -> MemoryApp? in
            guard app.kind == .regular, !app.isTerminated, app.pid != ownPID, app.pid > 0 else { return nil }
            if let id = app.bundleID, excluded.contains(id) { return nil }
            guard let bytes = footprints[app.pid], bytes > 0 else { return nil }
            return MemoryApp(pid: app.pid, bundleID: app.bundleID, name: app.name, footprint: bytes)
        }
        return Array(picked.sorted { $0.footprint != $1.footprint ? $0.footprint > $1.footprint : $0.name < $1.name }
            .prefix(max(0, limit)))
    }

    /// Adds every process's footprint to the nearest ancestor in `roots` (itself included). Processes outside
    /// any root's tree are ignored. Parent loops can't hang it.
    public static func totals(roots: Set<Int32>, parents: [Int32: Int32], footprints: [Int32: UInt64]) -> [Int32: UInt64] {
        attribute(roots: roots, parents: parents, values: footprints, empty: 0) { $0 += $1 }
    }

    /// `totals` for any additive measure (one figure, or every figure of `AppUsage` at once).
    static func attribute<Value>(roots: Set<Int32>, parents: [Int32: Int32], values: [Int32: Value], empty: Value,
                                 add: (inout Value, Value) -> Void) -> [Int32: Value] {
        var totals: [Int32: Value] = [:]
        for (pid, value) in values {
            var current = pid
            var hops = 0
            while !roots.contains(current) {
                guard let parent = parents[current], parent > 1, parent != current, hops < 64 else { current = -1; break }
                current = parent
                hops += 1
            }
            if current > 0 { add(&totals[current, default: empty], value) }
        }
        return totals
    }

    /// The physical footprint (what Activity Monitor's Memory column shows) of one process. Nil when it
    /// can't be read (another user's process, or it just quit).
    public static func footprint(pid: Int32) -> UInt64? { usage(pid: pid)?.ri_phys_footprint }

    /// Footprints of `roots` including their descendant processes (same user only). Read-only.
    public static func footprints(of roots: Set<Int32>) -> [Int32: UInt64] {
        perApp(roots) { $0.ri_phys_footprint }
    }

    /// One figure per root app, summed over the app and its descendant processes (same user only). Read-only.
    static func perApp(_ roots: Set<Int32>, measure: (rusage_info_v4) -> UInt64) -> [Int32: UInt64] {
        walk(roots, measure: measure, empty: 0) { $0 += $1 }
    }

    /// M26 (P14): every measure (memory, CPU time, disk bytes, energy) per root app from one process walk, so the
    /// memory, CPU, disk, energy and idle lists never walk the process table separately in one tick.
    public static func usage(of roots: Set<Int32>) -> [Int32: AppUsage] {
        walk(roots, measure: AppUsage.init, empty: AppUsage()) { $0.add($1) }
    }

    /// The walk itself: `proc_listallpids`, then `proc_pidinfo` (owner and parent) for every process the user owns,
    /// and `proc_pid_rusage` only for the processes that belong to a root's tree.
    ///
    /// Two passes on purpose. Reading a process's resource usage is the expensive half of the walk, and a process
    /// that isn't under a root is dropped by `attribute` anyway — so its usage was measured for nothing. On a Mac
    /// with a few hundred processes this cuts the kernel work per walk roughly in half, and the numbers are exactly
    /// the same as before.
    static func walk<Value>(_ roots: Set<Int32>, measure: (rusage_info_v4) -> Value, empty: Value,
                            add: (inout Value, Value) -> Void) -> [Int32: Value] {
        let uid = getuid()
        var parents: [Int32: Int32] = [:]
        for pid in allPIDs() where pid > 1 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == uid else { continue }
            parents[pid] = Int32(bitPattern: info.pbi_ppid)
        }
        var own: [Int32: Value] = [:]
        for pid in belongingToRoots(roots: roots, parents: parents) {
            if let usage = usage(pid: pid) { own[pid] = measure(usage) }
        }
        return attribute(roots: roots, parents: parents, values: own, empty: empty, add: add)
    }

    /// The processes whose parent chain reaches a root: each root and the processes below it.
    ///
    /// The same walk up `attribute` does, so the two agree on which processes count towards an app.
    static func belongingToRoots(roots: Set<Int32>, parents: [Int32: Int32]) -> [Int32] {
        var result: [Int32] = []
        for pid in parents.keys {
            if roots.contains(pid) { result.append(pid); continue }
            var current = pid
            var hops = 0
            while !roots.contains(current) {
                guard let parent = parents[current], parent > 1, parent != current, hops < 64 else { current = -1; break }
                current = parent
                hops += 1
            }
            if current > 0 { result.append(pid) }
        }
        return result
    }

    /// One process's resource usage; nil for another user's process or one that just quit.
    static func usage(pid: Int32) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? info : nil
    }

    static func allPIDs() -> [Int32] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else {
            coreLog.error("proc_listallpids failed: \(String(cString: strerror(errno)), privacy: .public)")
            return []
        }
        var pids = [Int32](repeating: 0, count: Int(estimate) + 64)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        return count > 0 ? Array(pids.prefix(Int(count))) : []
    }
}
