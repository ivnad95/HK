import Darwin
import Foundation

/// What one My Clutter walk found below a target folder.
struct ClutterInventory: Sendable {
    /// Regular files at least `minimumRecordSize` big, outside packages. Includes iCloud placeholders.
    var files: [ClutterFile] = []
    /// Package units with their measured totals.
    var packages: [ClutterFile] = []
    var filesSeen = 0
    var directories = 0
    var unreadable = 0
    var placeholders = 0
    /// Folders that hold a `.git` entry: working trees of code projects.
    var repositories: [String] = []
    /// M24b: folders with no direct content (see `FolderFacts`), and regular files of zero bytes, outside packages.
    var folders: [FolderFacts] = []
    var emptyFiles: [ClutterFile] = []
    /// errno for the target itself (0 = readable).
    var rootError: Int32 = 0
}

/// Parallel, read-only walk for My Clutter, built on `BulkReader` and `WalkState`.
///
/// - Hidden entries (names starting with ".") are skipped; symlinks are never followed;
///   directories are opened with `O_NOFOLLOW_ANY`; mount points are not crossed.
/// - Packages (`.app`, `.photoslibrary`, other bundles) are single units: files inside only add
///   to the package's size and are never listed, hashed or offered on their own.
/// - iCloud placeholders are recorded as such and never opened.
/// - A hard-linked file is recorded once, under the first path seen.
struct ClutterWalker: Sendable {
    var minimumRecordSize: Int64 = 1
    var progress: ScanProgress?
    /// Leaves a directory (and everything below it) out of the walk. Gets the full path.
    var excludeDirectory: (@Sendable (String) -> Bool)?
    /// Leaves a single file out. Gets the full path.
    var excludeFile: (@Sendable (String) -> Bool)?
    /// M26 P7: gather `FolderFacts` and zero-byte files (off for Smart Care's duplicates part).
    var collectEmpties = true
    var threadCount = max(2, ProcessInfo.processInfo.activeProcessorCount)

    /// Walks `root`, which must be a real (symlink-free) directory path.
    func walk(_ root: String) -> ClutterInventory {
        var inventory = ClutterInventory()
        let probe = openDirectoryNoFollow(root)
        guard probe >= 0 else {
            inventory.rootError = errno
            return inventory
        }
        close(probe)

        let state = WalkState(bucketCount: 0)
        let packages = PackageRegistry()
        let merged = InventoryBox()
        state.push([WalkJob(path: root, bucket: 0, counting: true, isRoot: true)], finishing: false)

        DispatchQueue.concurrentPerform(iterations: min(threadCount, 64)) { _ in
            disableDatalessMaterialization()
            let reader = BulkReader()
            var local = WorkerResult()
            var children: [WalkJob] = []
            while let job = state.next(cancelled: progress?.isCancelled ?? false) {
                process(job, reader: reader, state: state, packages: packages, local: &local, children: &children)
                state.push(children, finishing: true)
                children.removeAll(keepingCapacity: true)
            }
            merged.add(local)
        }

        let result = merged.result
        inventory.files = result.files
        inventory.filesSeen = result.filesSeen
        inventory.directories = result.directories
        inventory.unreadable = result.unreadable
        inventory.placeholders = result.placeholders
        inventory.repositories = result.repositories
        inventory.folders = result.folders
        inventory.emptyFiles = result.emptyFiles
        inventory.rootError = result.rootError
        inventory.packages = packages.finish(with: result.packageTotals)
        return inventory
    }

    private func process(_ job: WalkJob, reader: BulkReader, state: WalkState, packages: PackageRegistry,
                         local: inout WorkerResult, children: inout [WalkJob]) {
        let fd = openDirectoryNoFollow(job.path)
        guard fd >= 0 else {
            if job.isRoot { local.rootError = errno } else { local.unreadable += 1 }
            return
        }
        defer { close(fd) }
        local.directories += 1
        let inPackage = job.bucket > 0
        var seen = 0
        var content = FolderContent()
        let status = reader.forEachEntry(directoryFD: fd) { entry in
            seen += 1
            if entry.error != 0 {
                local.unreadable += 1
                content.holds = true
            } else if inPackage {
                countInsidePackage(entry, job: job, state: state, local: &local, children: &children)
            } else {
                handle(entry, job: job, state: state, packages: packages, local: &local, content: &content,
                       children: &children)
            }
        }
        if status != 0 {
            if job.isRoot { local.rootError = status } else { local.unreadable += 1 }
            content.holds = true
        }
        // M24b: a folder with no direct content is a candidate for Empty Folders; the target itself never is.
        if collectEmpties, !inPackage, !job.isRoot, !content.holds {
            local.folders.append(FolderFacts(path: job.path, childDirectories: content.childDirectories,
                                             modified: Self.modified(fd)))
        }
        progress?.record(path: job.path, items: seen)
    }

    /// An entry outside any package. Everything but a child folder and `.DS_Store` is content the folder holds.
    private func handle(_ entry: BulkEntry, job: WalkJob, state: WalkState, packages: PackageRegistry,
                        local: inout WorkerResult, content: inout FolderContent, children: inout [WalkJob]) {
        if entry.nameLength == 0 { return }
        // Hidden entries (.Trash, .git, dotfiles) are app or system data, never clutter.
        if entry.namePointer?.load(as: UInt8.self) == 0x2E {
            let name = entry.name
            if name == ".git" { local.repositories.append(job.path) }
            if name != ".DS_Store" { content.holds = true } // Finder recreates .DS_Store: it doesn't fill a folder
            return
        }
        if entry.isDataless {
            content.holds = true
            local.placeholders += 1
            if entry.type == BulkEntry.typeRegular, entry.logicalSize >= minimumRecordSize {
                let path = PathUtils.join(job.path, entry.name)
                if excludeFile?(path) != true { local.files.append(record(entry, path: path, isPackage: false)) }
            }
            return
        }
        if entry.isDirectory {
            if queueDirectory(entry, job: job, packages: packages, children: &children) {
                content.childDirectories += 1
            } else {
                content.holds = true
            }
            return
        }
        content.holds = true
        guard entry.type == BulkEntry.typeRegular else { return } // symlinks and specials: never followed
        local.filesSeen += 1
        // M26 P1: most files are under the record minimum; neither their path nor the exclusion test is needed.
        // The size decides before the hard-link check too: every link of one inode has the same size.
        let isEmpty = entry.logicalSize == 0
        guard isEmpty ? collectEmpties : entry.logicalSize >= minimumRecordSize else { return }
        if entry.linkCount > 1, !state.firstSighting(device: entry.device, fileID: entry.fileID) { return }
        let path = PathUtils.join(job.path, entry.name)
        guard excludeFile?(path) != true else { return }
        if isEmpty {
            local.emptyFiles.append(record(entry, path: path, isPackage: false))
        } else {
            local.files.append(record(entry, path: path, isPackage: false))
        }
    }

    /// Queues a child folder. Returns true for a plain folder the walk goes into; false for a mount point, an
    /// excluded folder, or a package (queued as a unit, so it counts as content of its parent).
    private func queueDirectory(_ entry: BulkEntry, job: WalkJob, packages: PackageRegistry,
                                children: inout [WalkJob]) -> Bool {
        if entry.isMountPoint { return false }
        let name = entry.name
        let path = PathUtils.join(job.path, name)
        if excludeDirectory?(path) == true { return false }
        if FileTypes.isPackage(directoryName: name) {
            let index = packages.register(record(entry, path: path, isPackage: true))
            children.append(WalkJob(path: path, bucket: index + 1, counting: true, isRoot: false))
            return false
        }
        children.append(WalkJob(path: path, bucket: 0, counting: true, isRoot: false))
        return true
    }

    /// The open folder's modification time, seconds since 1970 (now when it can't be read: treated as just changed).
    private static func modified(_ fd: Int32) -> Int {
        var info = stat()
        return fstat(fd, &info) == 0 ? Int(info.st_mtimespec.tv_sec) : Int(Date().timeIntervalSince1970)
    }

    /// Inside a package everything only adds to the package's totals (hidden files included).
    private func countInsidePackage(_ entry: BulkEntry, job: WalkJob, state: WalkState,
                                    local: inout WorkerResult, children: inout [WalkJob]) {
        if entry.isDataless { return }
        if entry.isDirectory {
            if !entry.isMountPoint {
                children.append(WalkJob(path: PathUtils.join(job.path, entry.name), bucket: job.bucket,
                                        counting: true, isRoot: false))
            }
            return
        }
        guard entry.type == BulkEntry.typeRegular else { return }
        local.filesSeen += 1
        if entry.linkCount > 1, !state.firstSighting(device: entry.device, fileID: entry.fileID) { return }
        local.packageTotals[job.bucket - 1, default: PackageTotals()].add(entry)
    }

    private func record(_ entry: BulkEntry, path: String, isPackage: Bool) -> ClutterFile {
        ClutterFile(path: path, allocatedSize: entry.allocatedSize, logicalSize: entry.logicalSize,
                    modified: Date(timeIntervalSince1970: TimeInterval(entry.modified)),
                    accessed: Date(timeIntervalSince1970: TimeInterval(entry.accessed)),
                    device: entry.device, inode: entry.fileID, isDataless: entry.isDataless, isPackage: isPackage)
    }
}

struct PackageTotals {
    var allocated: Int64 = 0
    var logical: Int64 = 0
    var latestModified = 0
    var latestAccessed = 0

    mutating func add(_ entry: BulkEntry) {
        allocated += entry.allocatedSize
        logical += entry.logicalSize
        latestModified = max(latestModified, entry.modified)
        latestAccessed = max(latestAccessed, entry.accessed)
    }

    mutating func add(_ other: PackageTotals) {
        allocated += other.allocated
        logical += other.logical
        latestModified = max(latestModified, other.latestModified)
        latestAccessed = max(latestAccessed, other.latestAccessed)
    }
}

/// What one folder was seen to hold, for Empty Folders.
private struct FolderContent {
    /// Anything but plain child folders and `.DS_Store`: the folder can't be empty.
    var holds = false
    var childDirectories = 0
}

private struct WorkerResult {
    var files: [ClutterFile] = []
    var packageTotals: [Int: PackageTotals] = [:]
    var filesSeen = 0
    var directories = 0
    var unreadable = 0
    var placeholders = 0
    var repositories: [String] = []
    var folders: [FolderFacts] = []
    var emptyFiles: [ClutterFile] = []
    var rootError: Int32 = 0
}

private final class InventoryBox: @unchecked Sendable {
    private let lock = NSLock()
    private var merged = WorkerResult()

    func add(_ local: WorkerResult) {
        lock.withLock {
            merged.files.append(contentsOf: local.files)
            merged.packageTotals.merge(local.packageTotals) { lhs, rhs in
                var sum = lhs
                sum.add(rhs)
                return sum
            }
            merged.filesSeen += local.filesSeen
            merged.directories += local.directories
            merged.unreadable += local.unreadable
            merged.placeholders += local.placeholders
            merged.repositories.append(contentsOf: local.repositories)
            merged.folders.append(contentsOf: local.folders)
            merged.emptyFiles.append(contentsOf: local.emptyFiles)
            if merged.rootError == 0 { merged.rootError = local.rootError }
        }
    }

    var result: WorkerResult { lock.withLock { merged } }
}

/// Package units discovered during the walk; their sizes are filled in at the end.
private final class PackageRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var units: [ClutterFile] = []

    func register(_ unit: ClutterFile) -> Int {
        lock.withLock {
            units.append(unit)
            return units.count - 1
        }
    }

    func finish(with totals: [Int: PackageTotals]) -> [ClutterFile] {
        lock.withLock {
            units.enumerated().map { index, unit in
                let total = totals[index] ?? PackageTotals()
                let modified = max(unit.modified.timeIntervalSince1970, TimeInterval(total.latestModified))
                let accessed = max(unit.accessed.timeIntervalSince1970, TimeInterval(total.latestAccessed))
                return ClutterFile(path: unit.path, allocatedSize: total.allocated, logicalSize: total.logical,
                                   modified: Date(timeIntervalSince1970: modified),
                                   accessed: Date(timeIntervalSince1970: accessed),
                                   device: unit.device, inode: unit.inode, isDataless: false, isPackage: true)
            }
        }
    }
}
