import Foundation

/// Read-only scan for app leftovers (bundle-ID-named Library items with no installed owner)
/// and unused installers (`.dmg`/`.pkg` in Downloads that aren't mounted).
public struct LeftoversScanner: Sendable {
    public let roots: Roots
    public let runner: (any CommandRunning)?
    public let ignore: [IgnoreRule]
    /// Extra "is an app with exactly this bundle ID installed anywhere?" check (Launch Services
    /// in the app; nothing in tests and fixtures, so results only depend on the fixture tree).
    public let isInstalledElsewhere: @Sendable (String) -> Bool
    public let pathGuard: PathGuard
    public var now = Date()
    public var ownBundleID = AppIdentity.bundleID

    public init(roots: Roots, runner: (any CommandRunning)?, ignore: [IgnoreRule] = [],
                pathGuard: PathGuard? = nil, isInstalledElsewhere: @escaping @Sendable (String) -> Bool = { _ in false }) {
        self.roots = roots
        self.runner = runner
        self.ignore = ignore
        self.pathGuard = pathGuard ?? PathGuard(roots: roots)
        self.isInstalledElsewhere = isInstalledElsewhere
    }

    public func scan(progress: ScanProgress = ScanProgress()) async -> ModuleResult {
        let started = Date()
        var mounted: Set<String>?
        if let runner { mounted = await MountedImages.paths(runner: runner) }
        let categories = await runBlocking { [self, mounted] in
            let snapshot = LibrarySnapshot.read(roots)
            let index = AppIndex.scan(roots, deep: true)
            return leftovers(snapshot, index: index, progress: progress) + installers(mounted: mounted, progress: progress)
        }
        return ModuleResult(module: .applications, categories: categories, startedAt: started, finishedAt: Date(),
                            wasCancelled: progress.isCancelled)
    }

    // MARK: Leftovers

    /// A Library entry with no installed owner; `note` says how it was attributed when not by its own name.
    struct Candidate {
        let entry: ListedEntry
        let root: URL
        let identifier: String
        let note: String?
    }

    func leftovers(_ snapshot: LibrarySnapshot, index: AppIndex, progress: ScanProgress) -> [CategoryResult] {
        var byCategory: [String: [Candidate]] = [:]
        var denied: Set<String> = []
        for folder in snapshot.folders {
            guard let category = folder.location.leftoverCategory else { continue }
            if folder.denied { denied.insert(category) }
            for entry in folder.entries {
                let identifier = folder.identifier(for: entry)
                guard isLeftover(identifier, index: index),
                      !ignore.excludes(module: .applications, path: entry.url.path, ownerBundleID: identifier) else { continue }
                let note = folder.containerIDs[entry.name].map { "container of \($0)" }
                byCategory[category, default: []].append(Candidate(entry: entry, root: folder.url, identifier: identifier, note: note))
            }
        }
        let vendors = Self.vendorNames(index)
        let infos = [LeftoversCatalog.support, LeftoversCatalog.caches, LeftoversCatalog.preferences,
                     LeftoversCatalog.containers, LeftoversCatalog.savedState, LeftoversCatalog.logs, LeftoversCatalog.webData]
        return infos.map { info in
            let found = byCategory[info.id] ?? []
            let totals = FileWalker(progress: progress).measure(found.map(\.entry.url))
            var unreadable = 0
            let items = zip(found, totals).map { candidate, total -> ScanItem in
                unreadable += total.unreadable + (PathUtils.isPermissionError(total.rootError) ? 1 : 0)
                let sibling = vendors[Self.vendorPrefix(candidate.identifier)]
                let notes = [candidate.note, sibling.map { "Same developer as \($0), which is installed. It may still use this." }]
                    .compactMap { $0 }
                return ScanItem(url: candidate.entry.url, allowedRoot: candidate.root, title: candidate.entry.name,
                                detail: notes.isEmpty ? nil : notes.joined(separator: " · "),
                                allocatedSize: total.allocated, logicalSize: total.logical, category: info.id,
                                ownerBundleID: candidate.identifier, ownerName: candidate.identifier, risk: .review,
                                lastUsed: candidate.entry.modified, isDirectory: candidate.entry.isDirectory,
                                canTrash: pathGuard.allows(candidate.entry.url, within: candidate.root))
            }
            return CategoryResult(info: info, items: items.sorted { $0.allocatedSize > $1.allocatedSize },
                                  needsPermission: denied.contains(info.id) ? .fullDiskAccess : nil,
                                  unreadableCount: unreadable)
        }
    }

    /// A bundle-ID-shaped name that no installed app claims. Apple's namespace never qualifies.
    func isLeftover(_ identifier: String, index: AppIndex) -> Bool {
        guard ComponentMatcher.looksLikeBundleID(identifier),
              !identifier.lowercased().hasPrefix("group."),
              !ComponentMatcher.isAppleNamespace(identifier),
              !ComponentMatcher.belongs(identifier, to: ownBundleID),
              index.owner(forFolderName: identifier) == nil else { return false }
        // `com.vendor.app.helper` belongs to an installed `com.vendor.app`.
        var parts = identifier.split(separator: ".")
        while parts.count >= 3 {
            if isInstalledElsewhere(parts.joined(separator: ".")) { return false }
            parts.removeLast()
        }
        return true
    }

    /// `com.vendor` → the name of an installed app from that developer.
    static func vendorNames(_ index: AppIndex) -> [String: String] {
        var names: [String: String] = [:]
        for app in index.apps.sorted(by: { $0.name < $1.name }) where !ComponentMatcher.isAppleNamespace(app.bundleID) {
            let prefix = vendorPrefix(app.bundleID)
            if names[prefix] == nil { names[prefix] = app.name }
        }
        return names
    }

    static func vendorPrefix(_ identifier: String) -> String {
        identifier.lowercased().split(separator: ".").prefix(2).joined(separator: ".")
    }

    // MARK: Installers

    static let imageExtensions: Set<String> = ["dmg"]
    static let packageExtensions: Set<String> = ["pkg", "mpkg"]

    /// `mounted` = real paths of attached disk images; nil when `hdiutil` couldn't be asked.
    func installers(mounted: Set<String>?, progress: ScanProgress) -> [CategoryResult] {
        let downloads = roots.home("Downloads")
        var entries: [ListedEntry] = []
        var denied = false
        switch DirectoryListing.list(downloads) {
        case .success(let top):
            for entry in top where !entry.name.hasPrefix(".") && !entry.isSymlink && !entry.isDataless {
                if Self.installerKind(entry.name) != nil {
                    entries.append(entry)
                } else if entry.isDirectory, !entry.name.contains("."), case .success(let nested) = DirectoryListing.list(entry.url) {
                    entries += nested.filter { !$0.isSymlink && !$0.isDataless && Self.installerKind($0.name) != nil }
                }
            }
        case .failure(let error):
            denied = error.code == .EACCES || error.code == .EPERM
        }
        entries.removeAll { entry in
            ignore.excludes(module: .applications, path: entry.url.path, ownerBundleID: nil)
                || (mounted?.contains(PathUtils.realPath(entry.url.path) ?? entry.url.path) ?? false)
        }
        let totals = FileWalker(progress: progress).measure(entries.map(\.url))
        var images: [ScanItem] = []
        var packages: [ScanItem] = []
        for (entry, total) in zip(entries, totals) where total.rootError == 0 {
            let isImage = Self.installerKind(entry.name) == LeftoversCatalog.diskImages.id
            let old = now.timeIntervalSince(entry.modified) > 7 * 86_400
            let unknownMount = isImage && mounted == nil
            let item = ScanItem(
                url: entry.url, allowedRoot: downloads, title: entry.name,
                detail: unknownMount ? "Couldn't check whether it's mounted" : nil,
                allocatedSize: total.allocated, logicalSize: total.logical,
                category: isImage ? LeftoversCatalog.diskImages.id : LeftoversCatalog.packages.id,
                risk: old && !unknownMount ? .safe : .review, lastUsed: entry.modified,
                isDirectory: entry.isDirectory, canTrash: pathGuard.allows(entry.url, within: downloads))
            if isImage { images.append(item) } else { packages.append(item) }
        }
        let need: PermissionNeed? = denied ? .fullDiskAccess : nil
        return [CategoryResult(info: LeftoversCatalog.diskImages, items: images.sorted { $0.allocatedSize > $1.allocatedSize },
                               needsPermission: need),
                CategoryResult(info: LeftoversCatalog.packages, items: packages.sorted { $0.allocatedSize > $1.allocatedSize },
                               needsPermission: need)]
    }

    static func installerKind(_ name: String) -> String? {
        let ext = (name as NSString).pathExtension.lowercased()
        if imageExtensions.contains(ext) { return LeftoversCatalog.diskImages.id }
        if packageExtensions.contains(ext) { return LeftoversCatalog.packages.id }
        return nil
    }
}

/// Disk images that are attached right now, from `hdiutil info -plist` (read-only).
public enum MountedImages {
    public static func paths(runner: any CommandRunning) async -> Set<String>? {
        do {
            let result = try await runner.run("/usr/bin/hdiutil", ["info", "-plist"])
            guard result.succeeded else {
                coreLog.error("hdiutil info failed: \(result.stderr, privacy: .public)")
                return nil
            }
            return parse(Data(result.stdout.utf8))
        } catch {
            coreLog.error("hdiutil info: \(error.description, privacy: .public)")
            return nil
        }
    }

    /// Real paths of every `images[].image-path`. Nil if the output isn't the expected plist.
    static func parse(_ data: Data) -> Set<String>? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let images = plist["images"] as? [[String: Any]] ?? []
        return Set(images.compactMap { $0["image-path"] as? String }.map { PathUtils.realPath($0) ?? $0 })
    }
}
