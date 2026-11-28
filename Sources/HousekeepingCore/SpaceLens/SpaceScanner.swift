import Darwin
import Foundation

/// Read-only parallel walk that builds a `SpaceTree`.
///
/// - Sizes are allocated sizes; a hard-linked file is counted once (first name seen).
/// - Symlinks are counted as small entries and never followed: every folder is opened with
///   `O_NOFOLLOW_ANY`. Mount points (other volumes) are never entered.
/// - Dataless iCloud placeholders are skipped without reading them.
/// - Memory stays bounded: every folder becomes a node, but only its `filesKeptPerFolder`
///   largest files of at least `minimumKeptFileSize` do; the rest are folded into one
///   "N smaller files" node. Names are stored as bytes in per-thread arenas.
/// - Stopping (via `ScanProgress.cancel`) keeps everything read so far; folders that weren't
///   reached are marked `.notScanned`.
public struct SpaceScanner: Sendable {
    /// Measured on a 7.4M-file home: these defaults halve peak memory compared with naming
    /// every file, and cost nothing visible (a 32 KiB file is a speck on any map).
    public var filesKeptPerFolder = 32
    public var minimumKeptFileSize: Int64 = 32 * 1024
    /// Real paths the walk must not enter (see `FirmlinkMap.exclusions`).
    public var excludedPaths: Set<String> = []
    /// Real path where EPERM means "Full Disk Access is missing" (the home folder). nil = everywhere.
    public var privacyScope: String?
    public var threadCount = max(2, ProcessInfo.processInfo.activeProcessorCount)
    /// Test hook, called with each folder's real path just before it is read.
    public var willReadFolder: (@Sendable (String) -> Void)?

    public init() {}

    /// Scans `url`. `name` labels the root (e.g. the volume name); defaults to the folder name.
    public func scan(_ url: URL, name: String? = nil, progress: ScanProgress = ScanProgress()) -> SpaceTree {
        let interval = BenchSignposts.begin("spaceLens.scan")
        defer { BenchSignposts.end("spaceLens.scan", interval) }
        let clock = ContinuousClock.now
        let started = Date()
        let rootURL = URL(fileURLWithPath: PathUtils.normalize(url.path), isDirectory: true)
        let rootName = name ?? (rootURL.path == "/" ? "/" : rootURL.lastPathComponent)
        var info = stat()
        // The chosen folder itself may be reached through a link (e.g. /tmp); nothing below it is.
        guard let real = PathUtils.realPath(rootURL.path), lstat(real, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR else {
            var stats = SpaceScanStats()
            stats.rootError = PathUtils.realPath(rootURL.path) == nil ? ENOENT : ENOTDIR
            return .unreadableRoot(rootURL, name: rootName, stats: stats)
        }

        let state = WalkState(bucketCount: 0)
        let collector = SpaceCollector()
        state.push([WalkJob(path: real, bucket: 0, counting: true, isRoot: true)], finishing: false)
        DispatchQueue.concurrentPerform(iterations: min(threadCount, 64)) { _ in
            disableDatalessMaterialization()
            let reader = BulkReader()
            var output = WalkOutput()
            var stats = SpaceScanStats()
            var jobs: [WalkJob] = []
            while let job = state.next(cancelled: progress.isCancelled) {
                read(job, reader: reader, state: state, collector: collector, output: &output,
                     stats: &stats, jobs: &jobs, progress: progress)
                state.push(jobs, finishing: true)
                jobs.removeAll(keepingCapacity: true)
            }
            collector.add(output, stats)
        }

        var stats = collector.stats
        stats.wasStopped = state.wasStopped
        stats.startedAt = started
        for output in collector.outputs {
            if let root = output.folders.first(where: { $0.id == 0 }), root.status != SpaceNode.Status.complete.rawValue {
                stats.rootError = root.errorCode
            }
        }
        let tree = SpaceTreeBuilder.build(rootURL: rootURL, rootName: rootName,
                                          rootModified: UInt32(clamping: info.st_mtimespec.tv_sec),
                                          outputs: collector.outputs, folderCount: collector.folderCount,
                                          stats: stats)
        return tree.withDuration((ContinuousClock.now - clock).spaceLensSeconds)
    }

    /// Reads one folder: its files are summed (largest kept), its sub-folders become jobs.
    private func read(_ job: WalkJob, reader: BulkReader, state: WalkState, collector: SpaceCollector,
                      output: inout WalkOutput, stats: inout SpaceScanStats, jobs: inout [WalkJob],
                      progress: ScanProgress) {
        willReadFolder?(job.path)
        var record = FolderRecord(id: Int32(job.bucket))
        let fd = openDirectoryNoFollow(job.path)
        guard fd >= 0 else {
            record.markUnreadable(errno, path: job.path, privacyScope: privacyScope, stats: &stats)
            record.entriesStart = output.entries.count
            output.folders.append(record)
            return
        }
        defer { close(fd) }
        stats.directories += 1
        var kept = TopFiles(limit: filesKeptPerFolder, minimum: minimumKeptFileSize)
        var folderNames: [String] = []
        var folderEntries: [EntryRecord] = []
        var seen = 0
        let status = reader.forEachEntry(directoryFD: fd) { entry in
            seen += 1
            if entry.error != 0 {
                stats.unreadable += 1
                return
            }
            if entry.isDataless {
                stats.datalessSkipped += 1
                record.hasCloudOnly = true
                return
            }
            if entry.isDirectory {
                if entry.isMountPoint {
                    stats.otherVolumesSkipped += 1
                    return
                }
                let name = entry.name
                if !excludedPaths.isEmpty, excludedPaths.contains(PathUtils.join(job.path, name)) {
                    stats.excludedPaths.append(PathUtils.join(job.path, name))
                    return
                }
                folderNames.append(name)
                var folder = output.store(entry)
                folder.photos = PathGuard.isPhotosLibrary(name)
                folderEntries.append(folder)
                return
            }
            if entry.type == BulkEntry.typeRegular, entry.linkCount > 1,
               !state.firstSighting(device: entry.device, fileID: entry.fileID) {
                stats.hardLinkDuplicates += 1
                return
            }
            stats.files += 1
            record.ownSize += entry.allocatedSize
            record.fileCount += 1
            kept.offer(size: entry.allocatedSize) { output.store(entry) }
        }
        if status != 0 {
            // Partly read: keep what was counted, but treat the folder as incomplete.
            record.markUnreadable(status, path: job.path, privacyScope: privacyScope, stats: &stats)
        }
        record.entriesStart = output.entries.count
        record.keptFiles = UInt16(kept.files.count)
        output.entries.append(contentsOf: kept.files.reversed()) // largest first
        if !folderEntries.isEmpty {
            record.subfolders = Int32(folderEntries.count)
            record.firstSubfolderID = collector.reserve(folderEntries.count)
            output.entries.append(contentsOf: folderEntries)
            for (offset, name) in folderNames.enumerated() {
                jobs.append(WalkJob(path: PathUtils.join(job.path, name), bucket: Int(record.firstSubfolderID) + offset,
                                    counting: true, isRoot: false))
            }
        }
        output.folders.append(record)
        progress.record(path: job.path, items: seen)
    }
}

/// One walker thread's output, in flat arrays so the walk allocates little per folder.
struct WalkOutput {
    /// UTF-8 names of kept files and of folders.
    var arena: [UInt8] = []
    var folders: [FolderRecord] = []
    /// Per folder, from `entriesStart`: its kept files (largest first), then its sub-folders.
    var entries: [EntryRecord] = []

    /// Copies the entry's name bytes into the arena.
    mutating func store(_ entry: BulkEntry) -> EntryRecord {
        let offset = UInt32(clamping: arena.count)
        if let pointer = entry.namePointer {
            arena.append(contentsOf: UnsafeRawBufferPointer(start: pointer, count: entry.nameLength))
        }
        return EntryRecord(nameOffset: offset, nameLength: UInt16(clamping: entry.nameLength),
                           modified: UInt32(clamping: entry.modified), size: entry.allocatedSize)
    }
}

struct EntryRecord {
    var nameOffset: UInt32
    var nameLength: UInt16
    var photos = false
    var modified: UInt32
    var size: Int64
}

struct FolderRecord {
    let id: Int32
    var status = SpaceNode.Status.complete.rawValue
    var errorCode: Int32 = 0
    var ownSize: Int64 = 0
    var fileCount: Int32 = 0
    var entriesStart = 0
    var keptFiles: UInt16 = 0
    var subfolders: Int32 = 0
    var firstSubfolderID: Int32 = 0
    /// An iCloud / File Provider placeholder was skipped here.
    var hasCloudOnly = false

    init(id: Int32) { self.id = id }

    mutating func markUnreadable(_ code: Int32, path: String, privacyScope: String?, stats: inout SpaceScanStats) {
        status = SpaceNode.Status.unreadable.rawValue
        errorCode = code
        stats.unreadable += 1
        if code == EPERM, privacyScope.map({ PathUtils.isInside(path, $0) }) ?? true {
            stats.privacyDenied += 1
            if stats.privacyDeniedSamples.count < SpaceScanStats.sampleLimit { stats.privacyDeniedSamples.append(path) }
        }
        if stats.unreadableSamples.count < SpaceScanStats.sampleLimit { stats.unreadableSamples.append(path) }
    }
}

/// Keeps a folder's `limit` largest files. Names are only stored for files that make the cut.
struct TopFiles {
    let limit: Int
    let minimum: Int64
    /// Ascending by size.
    private(set) var files: [EntryRecord] = []

    init(limit: Int, minimum: Int64) {
        self.limit = limit
        self.minimum = minimum
    }

    mutating func offer(size: Int64, _ make: () -> EntryRecord) {
        guard limit > 0, size >= minimum else { return }
        if files.count == limit {
            guard size > files[0].size else { return }
            files.removeFirst()
        }
        let file = make()
        let index = files.firstIndex { $0.size > size } ?? files.count
        files.insert(file, at: index)
    }
}

/// Folder IDs and finished outputs, shared by the walker threads.
final class SpaceCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var nextID: Int32 = 1
    private(set) var outputs: [WalkOutput] = []
    private(set) var stats = SpaceScanStats()

    /// Reserves `count` consecutive folder IDs. IDs grow monotonically, so a folder's ID is
    /// always greater than its parent's; the builder relies on that to roll sizes up.
    func reserve(_ count: Int) -> Int32 {
        lock.withLock {
            let first = nextID
            nextID += Int32(count)
            return first
        }
    }

    var folderCount: Int { lock.withLock { Int(nextID) } }

    func add(_ output: WalkOutput, _ batchStats: SpaceScanStats) {
        lock.withLock {
            outputs.append(output)
            stats.add(batchStats)
        }
    }
}

private extension Duration {
    var spaceLensSeconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
