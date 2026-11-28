import Foundation

/// One node of a Space Lens tree, materialised from the compact storage: a folder, a file, or
/// the "N smaller files" of a folder folded into one node (see `SpaceScanner`).
public struct SpaceNode: Sendable, Identifiable, Equatable {
    public enum Kind: UInt8, Sendable { case directory, file, smallerFiles }

    public enum Status: UInt8, Sendable {
        case complete
        /// The folder couldn't be opened (permission denied, privacy protection, vanished).
        case unreadable
        /// The scan was stopped before this folder was read.
        case notScanned
    }

    public let id: Int32
    /// -1 for the root.
    public let parent: Int32
    public let name: String
    public let kind: Kind
    public let status: Status
    /// Modification time in seconds since 1970; 0 when unknown.
    public let modified: UInt32
    /// Allocated bytes at or below this node; each inode counted once.
    public let size: Int64
    /// Files at or below this node. For `.smallerFiles`, how many files were folded together.
    public let fileCount: Int32
    /// Folders at or below this node that couldn't be read or weren't reached.
    public let incompleteCount: Int32
    /// A `*.photoslibrary` package is this node or lies below it.
    public let containsPhotosLibrary: Bool
    /// iCloud / File Provider placeholders (not on this Mac) lie below this folder.
    public let containsCloudOnlyItems: Bool
    public let isRemoved: Bool

    public var isDirectory: Bool { kind == .directory }
    public var modifiedDate: Date? { modified == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(modified)) }
}

/// Counters for one Space Lens scan.
public struct SpaceScanStats: Sendable, Equatable {
    public var files = 0
    public var directories = 0
    /// Folders that couldn't be read.
    public var unreadable = 0
    /// Of `unreadable`: refused with EPERM inside `SpaceScanner.privacyScope` (the home folder),
    /// which usually means Full Disk Access is missing. EPERM elsewhere is SIP or a system
    /// data vault, which Full Disk Access doesn't open, so it isn't counted here.
    public var privacyDenied = 0
    /// The first few unreadable folders, for the "couldn't read N folders" detail.
    public var unreadableSamples: [String] = []
    /// The first few folders counted in `privacyDenied`.
    public var privacyDeniedSamples: [String] = []
    public var datalessSkipped = 0
    /// Extra names of a hard-linked file that were not counted again.
    public var hardLinkDuplicates = 0
    /// Mount points met during the walk; other volumes are never entered.
    public var otherVolumesSkipped = 0
    /// Paths deliberately left out (firmlinked data-volume paths reached another way).
    public var excludedPaths: [String] = []
    public var wasStopped = false
    public var duration: TimeInterval = 0
    /// When the walk began (the earliest any size in the tree was measured).
    public var startedAt: Date?
    /// errno for the scanned folder itself (0 = readable).
    public var rootError: Int32 = 0

    public init() {}

    public var filesPerSecond: Double { duration > 0 ? Double(files) / duration : 0 }

    static let sampleLimit = 50

    mutating func add(_ other: SpaceScanStats) {
        files += other.files
        directories += other.directories
        unreadable += other.unreadable
        privacyDenied += other.privacyDenied
        unreadableSamples.append(contentsOf: other.unreadableSamples.prefix(max(0, Self.sampleLimit - unreadableSamples.count)))
        privacyDeniedSamples.append(contentsOf: other.privacyDeniedSamples.prefix(max(0, Self.sampleLimit - privacyDeniedSamples.count)))
        datalessSkipped += other.datalessSkipped
        hardLinkDuplicates += other.hardLinkDuplicates
        otherVolumesSkipped += other.otherVolumesSkipped
        excludedPaths.append(contentsOf: other.excludedPaths)
    }
}

/// The result of a Space Lens scan: a compact folder tree with rolled-up sizes.
///
/// The scanned data lives in shared, immutable storage (56 bytes per node, names in byte
/// arenas). Removing nodes only records an overlay, so a tree is cheap to copy and the
/// previous one can be kept for Undo.
public struct SpaceTree: Sendable {
    public static let rootID: Int32 = 0

    /// The scanned folder as chosen (not symlink-resolved). Node URLs are built from it.
    public let rootURL: URL
    public let stats: SpaceScanStats
    let storage: SpaceStorage
    private var removed: Set<Int32> = []
    private var sizeDelta: [Int32: Int64] = [:]
    private var countDelta: [Int32: Int32] = [:]

    init(rootURL: URL, storage: SpaceStorage, stats: SpaceScanStats) {
        self.rootURL = rootURL
        self.storage = storage
        self.stats = stats
    }

    public var nodeCount: Int { storage.records.count }
    public var ids: Range<Int32> { 0..<Int32(nodeCount) }
    public var root: SpaceNode { self[0] }

    public subscript(id: Int32) -> SpaceNode {
        let record = storage.records[Int(id)]
        return SpaceNode(id: id, parent: record.parent, name: storage.name(of: id),
                         kind: SpaceNode.Kind(rawValue: record.kind) ?? .file,
                         status: SpaceNode.Status(rawValue: record.status) ?? .complete,
                         modified: record.modified, size: size(of: id), fileCount: fileCount(of: id),
                         incompleteCount: record.incomplete, containsPhotosLibrary: record.photos,
                         containsCloudOnlyItems: record.cloudOnly, isRemoved: removed.contains(id))
    }

    public func size(of id: Int32) -> Int64 { storage.records[Int(id)].size + (sizeDelta[id] ?? 0) }
    func fileCount(of id: Int32) -> Int32 { storage.records[Int(id)].fileCount + (countDelta[id] ?? 0) }
    public func parent(of id: Int32) -> Int32 { storage.records[Int(id)].parent }

    /// Child IDs in storage order (folders, then files), without removed ones.
    public func childIDs(of id: Int32) -> [Int32] {
        let record = storage.records[Int(id)]
        let folders = record.firstFolder..<(record.firstFolder + record.folderCount)
        let files = record.firstFile..<(record.firstFile + Int32(record.fileNodes))
        return (Array(folders) + Array(files)).filter { !removed.contains($0) }
    }

    /// Children, largest first (ties by name).
    public func children(of id: Int32) -> [SpaceNode] {
        childIDs(of: id).map { self[$0] }.sorted {
            $0.size != $1.size ? $0.size > $1.size : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// The node's location. A `.smallerFiles` node maps to its folder.
    public func url(of id: Int32) -> URL {
        var names: [String] = []
        var cursor = id
        while cursor > 0 {
            if storage.records[Int(cursor)].kind != SpaceNode.Kind.smallerFiles.rawValue {
                names.append(storage.name(of: cursor))
            }
            cursor = parent(of: cursor)
        }
        var url = rootURL
        for name in names.reversed() { url.appendPathComponent(name) }
        return url
    }

    /// Root first, `id` last.
    public func ancestry(of id: Int32) -> [Int32] {
        var chain: [Int32] = []
        var cursor = id
        while cursor >= 0 {
            chain.append(cursor)
            cursor = parent(of: cursor)
        }
        return chain.reversed()
    }

    /// True when `ancestor` lies strictly above `id`.
    public func isAncestor(_ ancestor: Int32, of id: Int32) -> Bool {
        var cursor = parent(of: id)
        while cursor >= 0 {
            if cursor == ancestor { return true }
            cursor = parent(of: cursor)
        }
        return false
    }

    /// Removed itself or inside a removed folder.
    public func isGone(_ id: Int32) -> Bool {
        guard !removed.isEmpty else { return false }
        var cursor = id
        while cursor >= 0 {
            if removed.contains(cursor) { return true }
            cursor = parent(of: cursor)
        }
        return false
    }

    /// A copy without these nodes: each one's current size and file count are subtracted from
    /// every ancestor. The root can't be removed.
    public func removing(_ ids: some Sequence<Int32>) -> SpaceTree {
        var copy = self
        for id in Set(ids).sorted() where id > 0 && Int(id) < nodeCount && !copy.isGone(id) {
            let size = copy.size(of: id)
            let count = copy.fileCount(of: id)
            copy.removed.insert(id)
            var cursor = parent(of: id)
            while cursor >= 0 {
                copy.sizeDelta[cursor, default: 0] -= size
                copy.countDelta[cursor, default: 0] -= count
                cursor = parent(of: cursor)
            }
        }
        return copy
    }
}

/// Immutable node storage shared by tree copies.
final class SpaceStorage: Sendable {
    struct Record {
        var parent: Int32 = -1
        var nameArena: UInt16 = 0
        var nameLength: UInt16 = 0
        var nameOffset: UInt32 = 0
        var modified: UInt32 = 0
        var size: Int64 = 0
        var fileCount: Int32 = 0
        var incomplete: Int32 = 0
        /// Sub-folders are the contiguous IDs `firstFolder ..< firstFolder + folderCount`.
        var firstFolder: Int32 = 0
        var folderCount: Int32 = 0
        /// File nodes (kept files, then the folded node) are `firstFile ..< firstFile + fileNodes`.
        var firstFile: Int32 = 0
        var fileNodes: UInt16 = 0
        var kind: UInt8 = SpaceNode.Kind.directory.rawValue
        var status: UInt8 = SpaceNode.Status.complete.rawValue
        var photos = false
        var cloudOnly = false
    }

    let records: [Record]
    /// UTF-8 name bytes, one arena per walker thread.
    let arenas: [[UInt8]]
    let rootName: String

    init(records: [Record], arenas: [[UInt8]], rootName: String) {
        self.records = records
        self.arenas = arenas
        self.rootName = rootName
    }

    static let smallerFilesName = "Smaller files"

    func name(of id: Int32) -> String {
        if id == 0 { return rootName }
        let record = records[Int(id)]
        if record.kind == SpaceNode.Kind.smallerFiles.rawValue { return Self.smallerFilesName }
        let arena = arenas[Int(record.nameArena)]
        let start = Int(record.nameOffset)
        return String(decoding: arena[start..<(start + Int(record.nameLength))], as: UTF8.self)
    }
}

extension SpaceTree {
    /// A tree holding only the root, for a scan that couldn't start.
    static func unreadableRoot(_ rootURL: URL, name: String, stats: SpaceScanStats) -> SpaceTree {
        var root = SpaceStorage.Record()
        root.status = SpaceNode.Status.unreadable.rawValue
        root.incomplete = 1
        root.firstFolder = 1
        root.firstFile = 1
        return SpaceTree(rootURL: rootURL, storage: SpaceStorage(records: [root], arenas: [], rootName: name), stats: stats)
    }
}
