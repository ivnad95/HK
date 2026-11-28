import Darwin
import Foundation

/// What the app knows when a Cleanup scan starts. Cleanup, Smart Care and the menu-bar clean build it the same way
/// (`CleanupScanSetup.options`), so they agree on what's found and what's ticked.
public struct CleanupOptions: Sendable, Equatable {
    /// M8: Housekeeper's helper is on, so system caches and logs can be moved (risk review, never preselected).
    public var privileged: Bool
    /// Full Disk Access is granted, so other apps' containers can be read without macOS asking for each app.
    public var fullDiskAccess: Bool
    /// Bundle IDs of the apps running when the scan started (any case).
    public var openApps: Set<String>
    public var now: Date
    /// M22: the ages and project folders from Settings › Scanning.
    public var settings: CleanupSettings
    /// M24: where the user is working right now; nothing of it is ticked (`WorkInProgress`).
    public var work: WorkSignals

    public init(privileged: Bool = false, fullDiskAccess: Bool = false, openApps: Set<String> = [], now: Date = Date(),
                settings: CleanupSettings = CleanupSettings(), work: WorkSignals = WorkSignals()) {
        self.privileged = privileged
        self.fullDiskAccess = fullDiskAccess
        self.work = work
        self.openApps = Set(openApps.map { $0.lowercased() })
        self.now = now
        self.settings = settings
    }

    public func isOpen(_ bundleID: String?) -> Bool {
        bundleID.map { openApps.contains($0.lowercased()) } ?? false
    }
}

/// Read-only scan for every Cleanup category. Never creates, writes, renames or deletes.
public struct CleanupScanner: Sendable {
    public let roots: Roots
    public let ignore: [IgnoreRule]
    public let pathGuard: PathGuard
    public let options: CleanupOptions
    /// Category IDs not scanned at all. Smart Care and the menu-bar clean skip Package Caches: they're never ticked,
    /// and measuring them takes longest (a uv cache alone can hold a million files).
    public let skipping: Set<String>
    /// M24b: runs the read-only `simctl list` for the Simulator category (a fixture answers it in development roots).
    public let commands: any CommandRunning
    public var privileged: Bool { options.privileged }
    /// M26: receives seconds per category (always logged too); set by the bench.
    public var timings: CleanupTimings?

    /// What Smart Care and the menu-bar clean leave to the Cleanup module.
    public static let reviewOnlySlow: Set<String> = [CleanupCatalog.packageCaches.id, CleanupCatalog.simulatorCaches.id]

    public init(roots: Roots, ignore: [IgnoreRule] = [], pathGuard: PathGuard? = nil,
                options: CleanupOptions = CleanupOptions(), skipping: Set<String> = [],
                commands: any CommandRunning = ProcessCommandRunner()) {
        self.roots = roots
        self.ignore = ignore
        self.pathGuard = pathGuard ?? PathGuard(roots: roots)
        self.options = options
        self.skipping = skipping
        self.commands = commands
    }

    public init(roots: Roots, ignore: [IgnoreRule] = [], pathGuard: PathGuard? = nil, privileged: Bool) {
        self.init(roots: roots, ignore: ignore, pathGuard: pathGuard, options: CleanupOptions(privileged: privileged))
    }

    /// - Parameter partialAfter: when set and the scan takes longer, results so far are published through
    ///   `progress.partial` (unfinished categories as `isMeasuring` placeholders), then again as each one finishes.
    public func scan(progress: ScanProgress = ScanProgress(), partialAfter: Duration? = nil) async -> ModuleResult {
        let started = Date()
        async let apps = runBlocking { AppIndex.scan(roots) }
        async let simulators = simulatorList()
        let context = CleanupContext(roots: roots, apps: await apps, ignore: ignore, pathGuard: pathGuard,
                                     progress: progress, options: options, simulators: await simulators)
        let all: [(id: String, run: @Sendable (CleanupContext) -> CategoryResult)] = [
            ("userCaches", CleanupSources.userCaches), ("systemCaches", CleanupSources.systemCaches),
            ("userLogs", CleanupSources.userLogs), ("systemLogs", CleanupSources.systemLogs),
            ("brokenPreferences", CleanupSources.brokenPreferences), ("brokenLaunchItems", CleanupSources.brokenLaunchItems),
            ("documentVersions", CleanupSources.documentVersions), ("deletedUsers", CleanupSources.deletedUsers),
            ("mailAttachments", CleanupSources.mailAttachments), ("mailDownloads", CleanupSources.mailDownloads),
            ("trashBins", CleanupSources.trashBins), ("iosBackups", CleanupSources.iosBackups),
            ("aiModels", CleanupSources.aiModels), ("aiAppCaches", CleanupSources.aiAppCaches),
            // M18
            ("appWebCaches", CleanupSources.appWebCaches), ("containerCaches", CleanupSources.containerCaches),
            ("deviceUpdates", CleanupSources.deviceUpdates), ("xcodeBuildData", CleanupSources.xcodeBuildData),
            ("deviceSupport", CleanupSources.deviceSupport), ("simulatorCaches", CleanupSources.simulatorCaches),
            ("xcodeArchives", CleanupSources.xcodeArchives), ("packageCaches", CleanupSources.packageCaches),
            // M21
            ("projectDependencies", CleanupSources.projectDependencies), ("toolLeftovers", CleanupSources.toolLeftovers),
            // M24b
            ("toolCaches", CleanupSources.toolCaches),
        ]
        let sources = all.filter { !skipping.contains($0.id) }
        let collector = PartialResults(started: started, progress: progress,
                                       expected: CleanupCatalog.all.filter { !skipping.contains($0.id) })
        let timer = partialAfter.map { delay in
            Task {
                try? await Task.sleep(for: delay)
                if !Task.isCancelled { collector.deadlinePassed() }
            }
        }
        let results = await withTaskGroup(of: CategoryResult.self) { group in
            let timings = timings ?? CleanupTimings()
            for source in sources {
                group.addTask {
                    await runBlocking {
                        let clock = ContinuousClock()
                        let start = clock.now
                        let result = source.run(context)
                        timings.record(source.id, clock.now - start)
                        return result
                    }
                }
            }
            var collected: [CategoryResult] = []
            for await result in group {
                collected.append(result)
                collector.add(result)
            }
            return collected
        }
        timer?.cancel()
        return ModuleResult(module: .cleanup, categories: PartialResults.ordered(results),
                            startedAt: started, finishedAt: Date(), wasCancelled: progress.isCancelled)
    }

    /// What simctl lists, read alongside the app index; nothing when the Simulator category is skipped.
    func simulatorList() async -> SimulatorList {
        guard !skipping.contains(CleanupCatalog.simulatorCaches.id) else { return SimulatorList() }
        return await SimulatorList.read(roots: roots, commands: roots.readOnlyRunner(commands))
    }
}

/// Collects finished categories and, once the deadline has passed, publishes what's done so far.
final class PartialResults: @unchecked Sendable {
    private let lock = NSLock()
    private let started: Date
    private let progress: ScanProgress
    private let expected: [CategoryInfo]
    private var finished: [CategoryResult] = []
    private var pastDeadline = false

    init(started: Date, progress: ScanProgress, expected: [CategoryInfo] = CleanupCatalog.all) {
        self.started = started
        self.progress = progress
        self.expected = expected
    }

    func add(_ result: CategoryResult) {
        lock.withLock {
            finished.append(result)
            if pastDeadline { publish() }
        }
    }

    func deadlinePassed() {
        lock.withLock {
            pastDeadline = true
            publish()
        }
    }

    /// Caller holds the lock. Nothing is published once every category is in (the final result follows).
    private func publish() {
        let done = Set(finished.map(\.id))
        let waiting = expected.filter { !done.contains($0.id) }.map { info in
            var placeholder = CategoryResult(info: info)
            placeholder.isMeasuring = true
            return placeholder
        }
        guard !waiting.isEmpty, !progress.isCancelled else { return }
        progress.publish(partial: ModuleResult(module: .cleanup, categories: Self.ordered(finished + waiting),
                                               startedAt: started, finishedAt: Date()))
    }

    /// Catalogue position by ID, built once (P6: it was rebuilt on every partial publish).
    private static let order = Dictionary(uniqueKeysWithValues: CleanupCatalog.all.enumerated().map { ($1.id, $0) })

    static func ordered(_ categories: [CategoryResult]) -> [CategoryResult] {
        categories.sorted { order[$0.id, default: 99] < order[$1.id, default: 99] }
    }
}

/// Runs blocking file-system work on a GCD thread instead of the Swift concurrency pool.
public func runBlocking<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
    }
}

struct CleanupContext: Sendable {
    let roots: Roots
    let apps: AppIndex
    let ignore: [IgnoreRule]
    let pathGuard: PathGuard
    let progress: ScanProgress
    var options = CleanupOptions()
    /// M24b: simctl's device and runtime list, empty without Xcode.
    var simulators = SimulatorList()
    var privileged: Bool { options.privileged }

    func isIgnored(_ url: URL, owner: String?) -> Bool {
        ignore.excludes(module: .cleanup, path: url.path, ownerBundleID: owner)
    }
}

/// How a listed entry becomes a `ScanItem`. Returning nil from the classifier skips it.
struct ItemTraits {
    var title: String?
    var detail: String?
    var ownerBundleID: String?
    var ownerName: String?
    var risk: Risk = .safe
    var canTrash = true
    /// M18 age rule, applied after measuring: ticked only when nothing inside changed for this long, else review.
    var staleAfter: TimeInterval?
    /// M18: a better "last used" than the folder's date (e.g. Xcode's own last-opened date); the later one wins.
    var lastUsed: Date?
    /// M24: the project this item serves when it lives elsewhere (Xcode's build data), for the work-in-progress check.
    var project: String?
}

/// A candidate item before measurement.
struct Candidate {
    let url: URL
    let allowedRoot: URL
    let isDirectory: Bool
    let modified: Date?
    let traits: ItemTraits
}

enum ListOutcome {
    case listed([ListedEntry])
    case missing
    case denied
    case failed(String)
}

extension CleanupContext {
    func list(_ url: URL) -> ListOutcome {
        switch DirectoryListing.list(url) {
        case .success(let entries):
            return .listed(entries.filter { !$0.isDataless && $0.name != ".DS_Store" && $0.name != ".localized" })
        case .failure(let error) where error.code == .ENOENT || error.code == .ENOTDIR:
            return .missing
        case .failure(let error) where error.code == .EACCES || error.code == .EPERM:
            return .denied
        case .failure(let error):
            return .failed(error.localizedDescription)
        }
    }

    /// Owner traits from a folder/file name.
    func owner(of name: String) -> (id: String?, name: String?) {
        guard let owner = apps.owner(forFolderName: name) else { return (nil, nil) }
        return (owner.bundleID, owner.name)
    }

    /// Lists `root`'s children and turns each into a measured item.
    func childItems(of root: URL, info: CategoryInfo, permission: PermissionNeed, dropEmpty: Bool = true,
                    classify: (ListedEntry) -> ItemTraits?) -> CategoryResult {
        switch list(root) {
        case .missing:
            return CategoryResult(info: info)
        case .denied:
            return CategoryResult(info: info, needsPermission: permission)
        case .failed(let message):
            return CategoryResult(info: info, note: message)
        case .listed(let entries):
            let candidates = entries.compactMap { entry -> Candidate? in
                guard let traits = classify(entry) else { return nil }
                return Candidate(url: entry.url, allowedRoot: root, isDirectory: entry.isDirectory,
                                 modified: entry.modified, traits: traits)
            }
            return measure(candidates, info: info, dropEmpty: dropEmpty)
        }
    }

    /// Measures candidates in one parallel walk; applies the ignore list, the path guard, age rules and open owners.
    func measure(_ candidates: [Candidate], info: CategoryInfo, dropEmpty: Bool) -> CategoryResult {
        let kept = candidates.filter { !isIgnored($0.url, owner: $0.traits.ownerBundleID) }
        var walker = FileWalker(progress: progress)
        walker.threadCount = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
        walker.measuresSharing = true
        let totals = walker.measure(kept.map(\.url))
        let closeOwnerFirst = CleanupCatalog.closeOwnerFirst.contains(info.id)
        var items: [ScanItem] = []
        var unreadable = 0
        for (candidate, total) in zip(kept, totals) {
            unreadable += total.unreadable + (PathUtils.isPermissionError(total.rootError) ? 1 : 0)
            if total.rootError != 0 { continue }
            if dropEmpty && total.allocated == 0 { continue }
            let traits = candidate.traits
            let canTrash = info.actionable && traits.canTrash
                && pathGuard.allows(candidate.url, within: candidate.allowedRoot)
            // The newest file inside is the truest "last change"; the folder's own date only moves when an entry is
            // added or removed right inside it, so it's the fallback. An app's own date (Xcode's) counts too.
            let newest = total.newest > 0 ? Date(timeIntervalSince1970: TimeInterval(total.newest)) : nil
            let lastChange = traits.lastUsed.map { max(newest ?? $0, $0) } ?? newest ?? candidate.modified
            var risk = traits.risk
            var detail = traits.detail
            if let staleAfter = traits.staleAfter {
                let idle = lastChange.map { options.now.timeIntervalSince($0) } ?? 0
                risk = idle >= staleAfter ? .safe : .review
                if detail == nil { detail = CleanupText.age(idle: idle, threshold: staleAfter) }
            }
            if closeOwnerFirst && canTrash && options.isOpen(traits.ownerBundleID) {
                risk = .review
                detail = OpenOwners.note(traits.ownerName)
            }
            // M24: nothing of a project being worked on right now is ticked (see `WorkInProgress`).
            if canTrash, let activity = options.work.activity(for: traits.project ?? candidate.url.path) {
                risk = .review
                detail = WorkInProgress.note(activity)
            }
            var item = ScanItem(
                url: candidate.url, allowedRoot: candidate.allowedRoot, title: traits.title,
                detail: detail, allocatedSize: total.allocated, logicalSize: total.logical,
                category: info.id, ownerBundleID: traits.ownerBundleID,
                ownerName: traits.ownerName, risk: risk,
                lastUsed: lastChange, isDirectory: candidate.isDirectory, canTrash: canTrash)
            item.sharedSize = total.shared
            item.quitOwnerFirst = closeOwnerFirst && traits.ownerBundleID != nil
            item.project = traits.project
            items.append(item)
        }
        return CategoryResult(info: info, items: items.sorted { $0.allocatedSize > $1.allocatedSize },
                              unreadableCount: unreadable)
    }

    /// Items from fixed locations (`CleanupRules`): a named item inside its root, or every child of the root.
    func ruleItems(_ rules: [CleanupRules.Rule], info: CategoryInfo) -> CategoryResult {
        var candidates: [Candidate] = []
        var denied = false
        for rule in rules {
            let root = roots.home(rule.root)
            if let item = rule.item {
                // Exact name: on a case-insensitive disk a differently cased folder is someone else's.
                guard case .listed(let entries) = list(root),
                      let entry = entries.first(where: { $0.name == item }) else { continue }
                candidates.append(Candidate(url: entry.url, allowedRoot: root, isDirectory: entry.isDirectory,
                                            modified: entry.modified, traits: rule.traits(ofChild: false)))
            } else {
                switch list(root) {
                case .listed(let entries):
                    for entry in entries {
                        candidates.append(Candidate(url: entry.url, allowedRoot: root, isDirectory: entry.isDirectory,
                                                    modified: entry.modified, traits: rule.traits(ofChild: true)))
                    }
                case .denied: denied = true
                default: continue
                }
            }
        }
        var result = measure(candidates, info: info, dropEmpty: true)
        if denied { result.needsPermission = .fullDiskAccess }
        return result
    }

    /// Combines results from several roots into one category.
    func merge(_ parts: [CategoryResult], info: CategoryInfo) -> CategoryResult {
        CategoryResult(info: info,
                       items: parts.flatMap(\.items).sorted { $0.allocatedSize > $1.allocatedSize },
                       needsPermission: parts.compactMap(\.needsPermission).first,
                       unreadableCount: parts.reduce(0) { $0 + $1.unreadableCount },
                       note: parts.compactMap(\.note).first)
    }

    /// True when `path` (an absolute path from data, mapped into the roots) definitely doesn't exist.
    func isMissing(_ absolutePath: String) -> Bool {
        var info = stat()
        if stat(roots.mapped(absolutePath).path, &info) == 0 { return false }
        return errno == ENOENT || errno == ENOTDIR
    }
}
