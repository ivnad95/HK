import Darwin
import Foundation

/// Size totals for one measured root.
public struct WalkTotals: Sendable, Equatable {
    public var allocated: Int64 = 0
    public var logical: Int64 = 0
    public var files = 0
    public var directories = 0
    /// Sub-directories that couldn't be opened (permission denied etc.).
    public var unreadable = 0
    /// iCloud placeholders skipped without reading.
    public var datalessSkipped = 0
    /// Mount points not traversed.
    public var mountsSkipped = 0
    /// errno for the root itself (0 = readable). EACCES/EPERM mean "needs permission".
    public var rootError: Int32 = 0
    public var isDirectory = false
    /// Latest modification (Unix seconds) of anything counted: the last time something inside changed. 0 = unknown.
    public var newest = 0
    /// Allocated bytes that may stay on disk after removal: files with other hard links, and (with
    /// `measuresSharing`) APFS clones that may share blocks with files elsewhere. An upper bound.
    public var shared: Int64 = 0

    public init() {}

    mutating func add(_ other: WalkTotals) {
        allocated += other.allocated
        logical += other.logical
        files += other.files
        directories += other.directories
        unreadable += other.unreadable
        datalessSkipped += other.datalessSkipped
        mountsSkipped += other.mountsSkipped
        newest = max(newest, other.newest)
        shared += other.shared
        if rootError == 0 { rootError = other.rootError }
    }
}

/// What to do with a sub-directory the walker meets.
public enum DirectoryDecision: Sendable {
    case descend
    /// Descend, and count files below this point (see `countOnlyBelowMatches`).
    case descendCounting
    case skip
    /// Abort the whole walk (used by the path guard's descendant check).
    case stop
}

/// Parallel, read-only directory walker.
///
/// - Sizes are allocated sizes (`ATTR_FILE_ALLOCSIZE`).
/// - Symlinks are counted as links and never followed; directories are opened with
///   `O_NOFOLLOW_ANY`, so a walk can't escape its root through a link.
/// - Mount points are not crossed. Dataless iCloud placeholders are skipped.
/// - Hard-linked files are counted once per walk.
public struct FileWalker: Sendable {
    public var directoryFilter: (@Sendable (_ name: String, _ path: String) -> DirectoryDecision)?
    /// When true, files only count below a directory the filter answered `.descendCounting` for.
    public var countOnlyBelowMatches = false
    public var progress: ScanProgress?
    public var threadCount = max(2, ProcessInfo.processInfo.activeProcessorCount)
    /// Also read APFS clone flags so `WalkTotals.shared` includes clones (hard links are always counted).
    public var measuresSharing = false

    public init(progress: ScanProgress? = nil) { self.progress = progress }

    public func measure(_ url: URL) -> WalkTotals { measure([url])[0] }

    /// Measures every root; results are in the same order. Roots may be files or folders.
    public func measure(_ urls: [URL]) -> [WalkTotals] { run(urls).totals }

    /// True if any directory below `url` has a name matching `predicate`. Stops at the first match.
    public static func containsDirectory(in url: URL, where predicate: @escaping @Sendable (String) -> Bool) -> Bool {
        var walker = FileWalker()
        walker.directoryFilter = { name, _ in predicate(name) ? .stop : .descend }
        return walker.run([url]).wasStopped
    }

    /// A safety check must distinguish a clean walk from an incomplete one.
    public enum DirectorySearchResult: Sendable { case found, clear, incomplete }

    public static func searchDirectories(in url: URL, where predicate: @escaping @Sendable (String) -> Bool) -> DirectorySearchResult {
        var walker = FileWalker()
        walker.directoryFilter = { name, _ in predicate(name) ? .stop : .descend }
        let state = walker.run([url])
        if state.wasStopped { return .found }
        let totals = state.totals[0]
        if totals.rootError != 0 || totals.unreadable > 0 || totals.datalessSkipped > 0 || totals.mountsSkipped > 0 {
            return .incomplete
        }
        return .clear
    }

    func run(_ urls: [URL]) -> WalkState {
        let state = WalkState(bucketCount: urls.count)
        var jobs: [WalkJob] = []
        for (index, url) in urls.enumerated() {
            guard let path = PathUtils.location(url.path) else {
                state.totals[index].rootError = ENOENT
                continue
            }
            var info = stat()
            guard lstat(path, &info) == 0 else {
                state.totals[index].rootError = errno
                continue
            }
            let isDirectory = (info.st_mode & S_IFMT) == S_IFDIR
            state.totals[index].isDirectory = isDirectory
            if info.st_flags & UInt32(SF_DATALESS) != 0 {
                state.totals[index].datalessSkipped += 1
            } else if isDirectory {
                jobs.append(WalkJob(path: path, bucket: index, counting: !countOnlyBelowMatches, isRoot: true))
            } else if !countOnlyBelowMatches {
                let allocated = Int64(info.st_blocks) * 512
                state.totals[index].allocated += allocated
                state.totals[index].logical += Int64(info.st_size)
                state.totals[index].files += 1
                state.totals[index].newest = info.st_mtimespec.tv_sec
                if info.st_nlink > 1 || (measuresSharing && Self.mayShareBlocks(path)) {
                    state.totals[index].shared += allocated
                }
            }
        }
        guard !jobs.isEmpty else { return state }
        state.push(jobs, finishing: false)

        let workers = min(threadCount, 64)
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            disableDatalessMaterialization()
            let reader = BulkReader(sharing: measuresSharing)
            var local = [WalkTotals](repeating: WalkTotals(), count: urls.count)
            var children: [WalkJob] = []
            while let job = state.next(cancelled: progress?.isCancelled ?? false) {
                process(job, reader: reader, state: state, local: &local, children: &children)
                state.push(children, finishing: true)
                children.removeAll(keepingCapacity: true)
            }
            state.merge(local)
        }
        return state
    }

    private func process(_ job: WalkJob, reader: BulkReader, state: WalkState,
                         local: inout [WalkTotals], children: inout [WalkJob]) {
        let fd = openDirectoryNoFollow(job.path)
        guard fd >= 0 else {
            let code = errno
            if job.isRoot { local[job.bucket].rootError = code } else { local[job.bucket].unreadable += 1 }
            return
        }
        defer { close(fd) }
        local[job.bucket].directories += 1
        var seen = 0
        let counting = job.counting
        // P3: a cancelled scan stops between batches of one directory, not only between directories.
        let stopCheck: (() -> Bool)? = progress.map { progress in { progress.isCancelled } }
        let status = reader.forEachEntry(directoryFD: fd, shouldStop: stopCheck) { entry in
            seen += 1
            if entry.error != 0 {
                local[job.bucket].unreadable += 1
                return
            }
            if entry.isDataless {
                local[job.bucket].datalessSkipped += 1
                return
            }
            if entry.isDirectory {
                if entry.isMountPoint { local[job.bucket].mountsSkipped += 1; return }
                let childPath = PathUtils.join(job.path, entry.name)
                var counting = job.counting
                if let directoryFilter {
                    switch directoryFilter(entry.name, childPath) {
                    case .descend: break
                    case .descendCounting: counting = true
                    case .skip: return
                    case .stop:
                        state.stop()
                        return
                    }
                }
                children.append(WalkJob(path: childPath, bucket: job.bucket, counting: counting, isRoot: false))
                return
            }
            guard counting else { return }
            if entry.type == BulkEntry.typeRegular, entry.linkCount > 1,
               !state.firstSighting(device: entry.device, fileID: entry.fileID) {
                return
            }
            local[job.bucket].allocated += entry.allocatedSize
            local[job.bucket].logical += entry.logicalSize
            local[job.bucket].files += 1
            local[job.bucket].newest = max(local[job.bucket].newest, entry.modified)
            if entry.linkCount > 1 || entry.mayShareBlocks { local[job.bucket].shared += entry.allocatedSize }
        }
        if status == ECANCELED { return } // the walk is stopping; `next(cancelled:)` ends every worker
        if status != 0 {
            if job.isRoot { local[job.bucket].rootError = status } else { local[job.bucket].unreadable += 1 }
        }
        progress?.record(path: job.path, items: seen)
    }

    /// Clone flag for a single file given as a walk root (folders get it from the bulk read).
    static func mayShareBlocks(_ path: String) -> Bool {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_EXT_FLAGS)
        var buffer = (UInt32(0), UInt64(0))
        let status = withUnsafeMutableBytes(of: &buffer) { raw in
            getattrlist(path, &list, raw.baseAddress, raw.count, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW))
        }
        guard status == 0 else { return false }
        let flags = withUnsafeBytes(of: &buffer) { $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self) }
        return flags & UInt64(EF_MAY_SHARE_BLOCKS) != 0
    }
}

struct WalkJob {
    let path: String
    let bucket: Int
    let counting: Bool
    let isRoot: Bool
}

/// Shared work stack + termination detection for the walker's worker threads.
final class WalkState: @unchecked Sendable {
    private let condition = NSCondition()
    private var stack: [WalkJob] = []
    private var active = 0
    private var stopped = false
    private let inodeLock = NSLock()
    private var inodes = Set<InodeKey>()
    var totals: [WalkTotals]

    struct InodeKey: Hashable {
        let device: Int32
        let fileID: UInt64
    }

    init(bucketCount: Int) {
        totals = [WalkTotals](repeating: WalkTotals(), count: bucketCount)
    }

    /// Next job, or nil when the walk is complete, stopped or cancelled.
    func next(cancelled: Bool) -> WalkJob? {
        condition.lock()
        defer { condition.unlock() }
        if cancelled { stopped = true }
        while true {
            if stopped {
                condition.broadcast()
                return nil
            }
            if let job = stack.popLast() {
                active += 1
                return job
            }
            if active == 0 {
                condition.broadcast()
                return nil
            }
            condition.wait()
        }
    }

    /// Adds jobs; `finishing` marks the caller's current job as done.
    func push(_ jobs: [WalkJob], finishing: Bool) {
        condition.lock()
        stack.append(contentsOf: jobs)
        if finishing { active -= 1 }
        if !jobs.isEmpty || active == 0 { condition.broadcast() }
        condition.unlock()
    }

    func stop() {
        condition.lock()
        stopped = true
        condition.broadcast()
        condition.unlock()
    }

    var wasStopped: Bool {
        condition.lock()
        defer { condition.unlock() }
        return stopped
    }

    func firstSighting(device: Int32, fileID: UInt64) -> Bool {
        inodeLock.withLock { inodes.insert(InodeKey(device: device, fileID: fileID)).inserted }
    }

    func merge(_ local: [WalkTotals]) {
        condition.lock()
        for index in local.indices { totals[index].add(local[index]) }
        condition.unlock()
    }
}
