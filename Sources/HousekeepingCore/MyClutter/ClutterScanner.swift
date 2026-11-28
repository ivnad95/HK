import Darwin
import Foundation

/// Read-only My Clutter scan of one target folder: Large & Old (Spotlight first, walk as
/// fallback), Duplicates, Similar Images and Downloads. Never creates, writes, renames or deletes.
public struct ClutterScanner: Sendable {
    public let roots: Roots
    /// The folder to look in (default: home). Items may only be trashed inside it.
    public let target: URL
    public let ignore: [IgnoreRule]
    public let pathGuard: PathGuard
    public var options: ClutterOptions
    /// Spotlight seam: tests replace it; the default runs a real (read-only) query.
    var spotlight: @Sendable (_ folder: String, _ minimumSize: Int64) -> SpotlightOutcome = SpotlightSearch.largeItems
    /// Test hook: every path the duplicate finder opens for reading.
    var onRead: (@Sendable (String) -> Void)?
    /// M19: what earlier scans learnt about unchanged files. The scan only reads it and adds to it in memory; the caller
    /// saves it afterwards. Nil: everything is read again.
    public var memo: ContentMemo?

    public init(roots: Roots, target: URL? = nil, ignore: [IgnoreRule] = [], options: ClutterOptions = ClutterOptions(),
                pathGuard: PathGuard? = nil) {
        self.roots = roots
        self.target = target ?? roots.home
        self.ignore = ignore
        self.options = options
        self.pathGuard = pathGuard ?? PathGuard(roots: roots)
    }

    public func scan(progress: ScanProgress = ScanProgress()) async -> ClutterReport {
        let started = Date()
        guard let realTarget = PathUtils.realPath(target.path), PathUtils.isDirectory(realTarget) else {
            return ClutterReportBuilder.missingTarget(target, started: started)
        }
        memo?.beginScan()
        defer { memo?.endScan() }
        let context = ClutterContext(scanner: self, realTarget: realTarget, progress: progress)
        let options = options
        let spotlight = spotlight
        async let spotlightOutcome: SpotlightOutcome = runBlocking {
            options.useSpotlight ? spotlight(realTarget, options.largeMinimum) : .unavailable("off")
        }
        async let downloads = runBlocking { options.includeDownloads ? DownloadsLens.scan(context) : DownloadsLens.Part() }
        // M26 P5: the memo's JSON is decoded while the walk runs, not under the lock inside the first hasher thread.
        let memo = memo
        async let memoLoad: Double = runBlocking { memo?.preload() ?? 0 }

        var stats = ClutterStats()
        var clock = Date()
        let inventory = await runBlocking { context.walker.walk(realTarget) }
        stats.walkSeconds = Date().timeIntervalSince(clock)
        stats.filesSeen = inventory.filesSeen
        stats.directories = inventory.directories
        stats.unreadable = inventory.unreadable
        stats.placeholders = inventory.placeholders
        stats.packages = inventory.packages.count
        stats.memoLoadSeconds = await memoLoad

        clock = Date()
        let finder = DuplicateFinder(minimumSize: options.duplicateMinimum, progress: progress, onRead: onRead, memo: memo)
        let duplicates = progress.isCancelled ? DuplicateFinder.Outcome() : await runBlocking { finder.find(in: inventory.files) }
        stats.duplicateSeconds = Date().timeIntervalSince(clock)
        stats.duplicateCandidates = duplicates.candidates
        stats.fullHashed = duplicates.fullHashed
        stats.bytesRead = duplicates.bytesRead
        stats.unreadable += duplicates.unreadable
        stats.partialSeconds = duplicates.partialSeconds
        stats.fullSeconds = duplicates.fullSeconds
        stats.partialBytes = duplicates.partialBytes
        stats.fullFromMemo = duplicates.fullFromMemo

        clock = Date()
        let images = context.similarCandidates(inventory.files, excluding: duplicates.groups)
        let similarFinder = SimilarImageFinder(maxDistance: options.similarDistance, maxImages: options.maxImages,
                                               progress: progress, memo: memo)
        let similar = progress.isCancelled ? SimilarImageFinder.Outcome() : await runBlocking { similarFinder.find(in: images) }
        stats.similarSeconds = Date().timeIntervalSince(clock)
        stats.imagesHashed = similar.hashed
        stats.imagesCapped = similar.capped
        stats.imagesFromMemo = similar.fromMemo
        stats.similarFingerprintSeconds = similar.fingerprintSeconds
        stats.similarClusterSeconds = similar.clusterSeconds

        let builder = ClutterReportBuilder(context: context, started: started)
        let report = builder.build(inventory: inventory, spotlight: await spotlightOutcome, duplicates: duplicates,
                                   similar: similar, downloads: await downloads, stats: stats)
        coreLog.notice("my clutter scan: \(report.stats.summary, privacy: .public)")
        return report
    }
}

/// Shared, immutable facts for one scan.
struct ClutterContext: Sendable {
    let roots: Roots
    let realTarget: String
    let realHome: String
    let homeLibrary: String
    let ignore: [IgnoreRule]
    let pathGuard: PathGuard
    let options: ClutterOptions
    let progress: ScanProgress
    /// M26: seconds spent in `guardChecks` over the whole scan (several call sites), for `ClutterStats`.
    let guardTally = SecondsTally()

    init(scanner: ClutterScanner, realTarget: String, progress: ScanProgress) {
        roots = scanner.roots
        self.realTarget = realTarget
        realHome = PathUtils.resolvePartially(scanner.roots.home.path)
        homeLibrary = PathUtils.resolvePartially(scanner.roots.home("Library").path)
        ignore = scanner.ignore
        pathGuard = scanner.pathGuard
        options = scanner.options
        self.progress = progress
    }

    var targetURL: URL { URL(fileURLWithPath: realTarget, isDirectory: true) }

    func isIgnored(_ path: String) -> Bool { ignore.excludes(module: .myClutter, path: path, ownerBundleID: nil) }

    /// Folders that tools fill and manage themselves (dependencies, build caches). Removing one
    /// file inside breaks the project that owns it, so they're never walked.
    static let toolManagedFolders: Set<String> = ["node_modules", "bower_components", "__pycache__", "site-packages",
                                                  "Pods", "Carthage", "DerivedData"]

    /// `~/Library` holds app data, not the user's files; it's skipped unless it *is* the target.
    func isExcludedDirectory(_ path: String) -> Bool {
        Self.toolManagedFolders.contains((path as NSString).lastPathComponent)
            || path.caseInsensitiveCompare(homeLibrary) == .orderedSame || isIgnored(path)
    }

    var walker: ClutterWalker {
        var walker = ClutterWalker(minimumRecordSize: options.recordMinimum, progress: progress)
        walker.collectEmpties = options.includeEmpties
        let context = self
        walker.excludeDirectory = { context.isExcludedDirectory($0) }
        if !ignore.isEmpty { walker.excludeFile = { context.isIgnored($0) } }
        return walker
    }

    /// Images to fingerprint: local, big enough, and only one copy per duplicate set.
    func similarCandidates(_ files: [ClutterFile], excluding groups: [DuplicateGroup]) -> [ClutterFile] {
        var extraCopies = Set<String>()
        for group in groups {
            for copy in group.copies.sorted(by: KeepPolicy.keepFirst).dropFirst() { extraCopies.insert(copy.file.path) }
        }
        return files.filter {
            !$0.isDataless && !$0.isPackage && $0.allocatedSize >= options.imageMinimum
                && !extraCopies.contains($0.path) && FileTypes.isImage($0.name)
        }
    }

    /// A Spotlight result is used only where the walk would have looked: inside the target, not
    /// hidden, not in ~/Library or an ignored folder, and not inside a package.
    func isEligible(spotlightPath path: String) -> Bool {
        guard PathUtils.isStrictlyInside(path, realTarget), !isIgnored(path) else { return false }
        let relative = path.dropFirst(realTarget == "/" ? 1 : realTarget.count + 1)
        let components = relative.split(separator: "/")
        guard !components.contains(where: { $0.hasPrefix(".") }) else { return false }
        var current = realTarget
        for component in components.dropLast() {
            current = PathUtils.join(current, String(component))
            if isExcludedDirectory(current) || FileTypes.isPackage(directoryName: String(component)) { return false }
        }
        return true
    }

    /// `~/Pictures/Trips` style folder text for an item.
    func displayFolder(of path: String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        if PathUtils.isInside(folder, realHome) { return "~" + folder.dropFirst(realHome.count) }
        return folder
    }

    /// The path guard's verdict for each path (may it be acted on inside the target?), checked in parallel.
    func guardChecks(_ paths: [String]) -> [String: Bool] {
        let clock = Date()
        defer { guardTally.add(Date().timeIntervalSince(clock)) }
        let unique = Array(Set(paths))
        let pathGuard = pathGuard
        // M26 P4: the target is resolved once for the batch (an unresolvable root refuses everything, as `validate` does);
        // `isDirectory: false` only spares the stat `URL(fileURLWithPath:)` would do, the path string is the same.
        guard let root = PathUtils.realPath(targetURL.path) else {
            return Dictionary(uniqueKeysWithValues: unique.map { ($0, false) })
        }
        let verdicts = Parallel.map(count: unique.count, threads: max(2, ProcessInfo.processInfo.activeProcessorCount),
                                    makeState: { () }) { _, index in
            pathGuard.allows(URL(fileURLWithPath: unique[index], isDirectory: false), withinReal: root)
        }
        return Dictionary(uniqueKeysWithValues: zip(unique, verdicts.map { $0 ?? false }))
    }

    func facet(_ file: ClutterFile, lastUsed: Date? = nil, neverPreselected: String? = nil) -> ClutterFacet {
        let candidates = [lastUsed, file.accessed, file.modified].compactMap { $0 }
        return ClutterFacet(kind: FileTypes.kind(ofName: file.name, isDirectory: file.isPackage),
                            sizeBand: SizeBand(bytes: file.isDataless ? file.logicalSize : file.allocatedSize),
                            lastAccess: candidates.max(), isPlaceholder: file.isDataless, isPackage: file.isPackage,
                            neverPreselected: neverPreselected)
    }
}

/// A thread-safe running total of seconds (M26 stage figures).
final class SecondsTally: @unchecked Sendable {
    private let lock = NSLock()
    private var total = 0.0
    func add(_ seconds: Double) { lock.withLock { total += seconds } }
    var value: Double { lock.withLock { total } }
}

/// Files in ~/Downloads grouped by where they came from. Movable; only `leftoverNote` items are ticked (M21).
enum DownloadsLens {
    struct Part: Sendable {
        var categories: [CategoryResult] = []
        var facets: [String: ClutterFacet] = [:]
        var included = false
    }

    static func scan(_ context: ClutterContext) -> Part {
        var part = Part()
        let downloads = PathUtils.resolvePartially(context.roots.home("Downloads").path)
        part.included = PathUtils.isInside(downloads, context.realTarget)
        guard part.included else { return part }
        let folder = URL(fileURLWithPath: downloads, isDirectory: true)
        let entries: [ListedEntry]
        switch DirectoryListing.list(folder) {
        case .success(let listed):
            entries = listed.filter { !$0.name.hasPrefix(".") && !$0.isSymlink && !context.isIgnored($0.url.path) }
        case .failure(let error) where error.code == .EACCES || error.code == .EPERM:
            part.categories = [CategoryResult(info: ClutterCatalog.downloadsEmpty, needsPermission: .fullDiskAccess)]
            return part
        case .failure(let error) where error.code == .ENOENT:
            part.categories = [CategoryResult(info: ClutterCatalog.downloadsEmpty)]
            return part
        case .failure(let error):
            part.categories = [CategoryResult(info: ClutterCatalog.downloadsEmpty, note: error.localizedDescription)]
            return part
        }
        let folders = entries.filter { $0.isDirectory && !$0.isDataless }
        let measured = FileWalker(progress: context.progress).measure(folders.map(\.url))
        let totals = Dictionary(uniqueKeysWithValues: zip(folders.map(\.url.path), measured))

        var bySource: [DownloadOrigins.Source: [ScanItem]] = [:]
        for entry in entries {
            let path = entry.url.path
            let origin = DownloadOrigins.origin(of: path)
            let source = DownloadOrigins.source(of: origin)
            let total = totals[path]
            let allocated = entry.isDataless ? 0 : total?.allocated ?? entry.allocatedSize
            let logical = total?.logical ?? entry.logicalSize
            let isPackage = entry.isDirectory && FileTypes.isPackage(directoryName: entry.name)
            let file = ClutterFile(path: path, allocatedSize: allocated, logicalSize: logical, modified: entry.modified,
                                   accessed: entry.modified, device: 0, inode: 0, isDataless: entry.isDataless,
                                   isPackage: isPackage)
            var facet = context.facet(file)
            if entry.isDirectory && !isPackage {
                facet = ClutterFacet(kind: .other, sizeBand: facet.sizeBand, lastAccess: facet.lastAccess,
                                     isPlaceholder: facet.isPlaceholder, isPackage: false, neverPreselected: nil)
            }
            part.facets[path] = facet
            let leftover = leftoverNote(entry, roots: context.roots)
            bySource[source, default: []].append(ScanItem(
                url: entry.url, allowedRoot: folder, title: entry.name,
                detail: leftover ?? detail(origin, source: source, entry: entry),
                allocatedSize: allocated, logicalSize: logical, category: source.id, risk: leftover == nil ? .review : .safe,
                lastUsed: origin.downloaded ?? entry.modified, isDirectory: entry.isDirectory,
                canTrash: !entry.isDataless))
        }
        part.categories = bySource.map { source, items in
            CategoryResult(info: ClutterCatalog.downloadCategory(source),
                           items: items.sorted { $0.allocatedSize > $1.allocatedSize })
        }
        .sorted { ($0.info.id == DownloadOrigins.Source.unknown.id ? 1 : 0, -$0.totalSize, $0.info.title)
                  < ($1.info.id == DownloadOrigins.Source.unknown.id ? 1 : 0, -$1.totalSize, $1.info.title) }
        if part.categories.isEmpty { part.categories = [CategoryResult(info: ClutterCatalog.downloadsEmpty)] }
        return part
    }

    static let partialSuffixes = [".crdownload", ".download", ".part", ".partial"]
    static let partialStale: TimeInterval = 86_400

    /// M21: downloads that are clearly done with, ticked: an unfinished download untouched for a day, or an
    /// "X Installer.app" whose app X is installed in /Applications.
    static func leftoverNote(_ entry: ListedEntry, roots: Roots, now: Date = Date()) -> String? {
        let name = entry.name.lowercased()
        if partialSuffixes.contains(where: name.hasSuffix), now.timeIntervalSince(entry.modified) >= partialStale {
            return "Unfinished download, untouched for a day"
        }
        if entry.isDirectory, entry.name.hasSuffix(" Installer.app") {
            let app = String(entry.name.dropLast(" Installer.app".count))
            if PathUtils.lstatError(roots.mapped("/Applications/\(app).app").path) == 0 {
                return "Installer of \(app), which is installed"
            }
        }
        return nil
    }

    private static func detail(_ origin: DownloadOrigins.Origin, source: DownloadOrigins.Source, entry: ListedEntry) -> String {
        if entry.isDataless { return "In iCloud · not downloaded" }
        var parts: [String] = []
        if let first = origin.whereFroms.first {
            let trimmed = first.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
            parts.append(trimmed.count > 70 ? String(trimmed.prefix(70)) + "…" : trimmed)
        }
        if source.kind == .site, let agent = origin.agent { parts.append("via \(DownloadOrigins.appName(agent))") }
        return parts.isEmpty ? "No download information" : parts.joined(separator: " · ")
    }
}
