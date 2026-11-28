import Foundation

/// File kinds used to facet My Clutter results (SPEC §2.6).
public enum FileKind: String, CaseIterable, Sendable, Codable {
    case archives, documents, videos, images, other

    public var title: String {
        switch self {
        case .archives: "Archives"
        case .documents: "Documents"
        case .videos: "Videos"
        case .images: "Images"
        case .other: "Other"
        }
    }

    public var symbol: String {
        switch self {
        case .archives: "archivebox"
        case .documents: "doc.text"
        case .videos: "film"
        case .images: "photo"
        case .other: "doc"
        }
    }
}

/// Size bands for large files. Decimal units, matching how sizes are displayed.
public enum SizeBand: String, CaseIterable, Sendable {
    case huge, large, small

    public static let hugeThreshold: Int64 = 1_000_000_000
    public static let largeThreshold: Int64 = 100_000_000

    public init(bytes: Int64) {
        if bytes > Self.hugeThreshold { self = .huge } else if bytes > Self.largeThreshold { self = .large } else { self = .small }
    }

    public var title: String {
        switch self {
        case .huge: "Huge · over 1 GB"
        case .large: "Large · over 100 MB"
        case .small: "Smaller"
        }
    }
}

/// "Not opened for more than…" filter for large files.
public enum AccessAge: String, CaseIterable, Sendable {
    case any, week, month, halfYear

    public var title: String {
        switch self {
        case .any: "Any time"
        case .week: "Over a week ago"
        case .month: "Over a month ago"
        case .halfYear: "Over 6 months ago"
        }
    }

    var days: Int? {
        switch self {
        case .any: nil
        case .week: 7
        case .month: 30
        case .halfYear: 182
        }
    }

    /// True when `lastAccess` is older than this age. An unknown date never counts as old.
    public func matches(_ lastAccess: Date?, now: Date = Date()) -> Bool {
        guard let days else { return true }
        guard let lastAccess else { return false }
        return now.timeIntervalSince(lastAccess) > TimeInterval(days) * 86_400
    }
}

/// Tunables for one My Clutter scan. Tests lower the minimums to keep fixtures small.
public struct ClutterOptions: Sendable {
    /// Files at least this big (allocated) are listed under Large & Old.
    public var largeMinimum: Int64 = 10_000_000
    /// Smaller files are not compared for duplicates (they free next to nothing).
    public var duplicateMinimum: Int64 = 32_768
    /// Smaller images are icons and thumbnails, not photos.
    public var imageMinimum: Int64 = 32_768
    /// dHash Hamming distance at or below which two images count as similar.
    public var similarDistance = 6
    /// Upper bounds that keep the review lists responsive on very large folders.
    public var maxImages = 20_000
    public var maxLargeItems = 5_000
    public var useSpotlight = true
    /// M26 P7: the Downloads lens and the Empty Folders / Zero-byte Files lens. Smart Care's duplicates part turns
    /// both off; everything they would have gathered (folder facts, empty files, their guard checks) is skipped.
    public var includeDownloads = true
    public var includeEmpties = true

    public init() {}

    var recordMinimum: Int64 { max(1, min(largeMinimum, duplicateMinimum, imageMinimum)) }
}

/// A file (or package unit) found by the My Clutter walk. Paths are real (symlink-free) paths.
struct ClutterFile: Sendable, Hashable {
    let path: String
    let allocatedSize: Int64
    let logicalSize: Int64
    let modified: Date
    let accessed: Date
    let device: Int32
    let inode: UInt64
    /// iCloud placeholder: listed, never opened, read or hashed.
    let isDataless: Bool
    /// A package (`.app`, `.photoslibrary`, other bundles) measured as one unit.
    let isPackage: Bool

    var name: String { (path as NSString).lastPathComponent }
}

/// Per-item facts the review uses for facets and markers, keyed by item ID (path).
public struct ClutterFacet: Sendable, Equatable {
    public let kind: FileKind
    public let sizeBand: SizeBand
    /// Most recent of Spotlight's last-used date, access time and modification time.
    public let lastAccess: Date?
    public let isPlaceholder: Bool
    public let isPackage: Bool
    /// Why a duplicate copy here is never preselected (Pictures, Documents, a code project), if so.
    public let neverPreselected: String?
}

/// A duplicate set or a group of similar images. Members are item IDs, best keeper first.
public struct ClutterSet: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable { case duplicates, similarImages }

    public let id: String
    public let kind: Kind
    public let category: String
    public let members: [String]
    /// The copy Housekeeper recommends keeping (never preselected).
    public var keeper: String { members[0] }
    /// Newest creation or modification date among members (fresh-only / recent-only filters).
    public let newest: Date
    /// Bytes that would be freed by removing every member except the keeper.
    public let reclaimable: Int64
    public let title: String
}

public enum SpotlightUse: Sendable, Equatable {
    case used(hits: Int)
    case empty
    case unavailable(String)
    case off
}

public struct ClutterStats: Sendable {
    public var filesSeen = 0
    public var directories = 0
    public var unreadable = 0
    public var placeholders = 0
    public var packages = 0
    public var spotlight: SpotlightUse = .off
    public var walkSeconds = 0.0
    public var duplicateSeconds = 0.0
    public var similarSeconds = 0.0
    public var buildSeconds = 0.0
    public var duplicateCandidates = 0
    public var fullHashed = 0
    public var bytesRead: Int64 = 0
    public var imagesHashed = 0
    public var largeCapped = false
    public var imagesCapped = false
    /// M19: stage figures and what the content memo answered without reading.
    public var partialSeconds = 0.0
    public var fullSeconds = 0.0
    public var partialBytes: Int64 = 0
    public var fullFromMemo = 0
    public var imagesFromMemo = 0
    /// M26: the similar stage split (decoding fingerprints vs clustering), the path-guard checks across the whole
    /// report, and the memo preload that overlaps the walk.
    public var similarFingerprintSeconds = 0.0
    public var similarClusterSeconds = 0.0
    public var guardSeconds = 0.0
    public var memoLoadSeconds = 0.0
    public init() {}

    /// One line of stage seconds and counts for the log (no paths).
    public var summary: String {
        func f(_ seconds: Double) -> String { String(format: "%.2f", seconds) }
        return "walk \(f(walkSeconds)) s (\(filesSeen) files, \(directories) dirs, \(packages) packages)"
            + " · memo load \(f(memoLoadSeconds)) s"
            + " · duplicates \(f(duplicateSeconds)) s (partial \(f(partialSeconds)) s, full \(f(fullSeconds)) s,"
            + " \(duplicateCandidates) candidates, \(fullHashed) full, \(fullFromMemo) from memo, \(bytesRead) bytes read)"
            + " · similar \(f(similarSeconds)) s (fingerprint \(f(similarFingerprintSeconds)) s,"
            + " cluster \(f(similarClusterSeconds)) s, \(imagesHashed) images, \(imagesFromMemo) from memo)"
            + " · guard \(f(guardSeconds)) s · build \(f(buildSeconds)) s"
    }
}

/// Everything one My Clutter scan found. `result` feeds the shared review flow; the rest
/// carries facets and duplicate/similar sets that the generic `ScanItem` can't express.
public struct ClutterReport: Sendable {
    public var result: ModuleResult
    public var facets: [String: ClutterFacet]
    public var sets: [ClutterSet]
    public var stats: ClutterStats
    public let target: URL
    /// Set indices by member ID.
    public let setIndex: [String: [Int]]
    /// Whether `~/Downloads` was inside the target and so was listed.
    public let includesDownloads: Bool

    init(result: ModuleResult, facets: [String: ClutterFacet], sets: [ClutterSet], stats: ClutterStats,
         target: URL, includesDownloads: Bool) {
        self.result = result
        self.facets = facets
        self.sets = sets
        self.stats = stats
        self.target = target
        self.includesDownloads = includesDownloads
        var index: [String: [Int]] = [:]
        for (position, set) in sets.enumerated() {
            for member in set.members { index[member, default: []].append(position) }
        }
        setIndex = index
    }

    public func sets(containing id: String) -> [ClutterSet] { (setIndex[id] ?? []).map { sets[$0] } }

    public func sets(in category: String) -> [ClutterSet] { sets.filter { $0.category == category } }
}
