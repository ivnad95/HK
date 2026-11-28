import Darwin
import Foundation

/// Turns the raw lens outputs into review items, facets and sets.
struct ClutterReportBuilder {
    let context: ClutterContext
    let started: Date

    struct LargeEntry {
        let file: ClutterFile
        let lastUsed: Date?
    }

    func build(inventory: ClutterInventory, spotlight: SpotlightOutcome, duplicates: DuplicateFinder.Outcome,
               similar: SimilarImageFinder.Outcome, downloads: DownloadsLens.Part, stats: ClutterStats) -> ClutterReport {
        let buildStarted = Date()
        var stats = stats
        let keep = KeepPolicy(roots: context.roots, repositories: inventory.repositories)
        // Walk-based facts win over the Downloads listing's (they include access times).
        var facets: [String: ClutterFacet] = [:]
        // The reason depends only on the folder, and many copies share folders.
        var reasons: [String: String?] = [:]
        func reason(_ path: String) -> String? {
            let folder = (path as NSString).deletingLastPathComponent
            if let cached = reasons[folder] { return cached }
            let value = keep.reason(path)
            reasons[folder] = value
            return value
        }
        func facet(_ file: ClutterFile, lastUsed: Date? = nil) -> ClutterFacet {
            context.facet(file, lastUsed: lastUsed, neverPreselected: reason(file.path))
        }
        var sets: [ClutterSet] = []

        let (large, spotlightUse, capped) = largeAndOld(inventory, spotlight)
        stats.spotlight = spotlightUse
        stats.largeCapped = capped
        let trashable = context.guardChecks(large.map(\.file.path) + duplicates.groups.flatMap { $0.copies.map(\.file.path) }
                                            + similar.groups.flatMap { $0.images.map(\.file.path) })
        func item(_ file: ClutterFile, category: String, risk: Risk, lastUsed: Date?, canTrash: Bool = true) -> ScanItem {
            let url = URL(fileURLWithPath: file.path, isDirectory: file.isPackage)
            return ScanItem(url: url, allowedRoot: context.targetURL, title: file.name,
                            detail: context.displayFolder(of: file.path),
                            allocatedSize: file.allocatedSize, logicalSize: file.logicalSize, category: category,
                            risk: risk, lastUsed: lastUsed, isDirectory: file.isPackage,
                            canTrash: canTrash && !file.isDataless && trashable[file.path] == true)
        }
        var largeItems: [FileKind: [ScanItem]] = [:]
        for entry in large {
            let built = facet(entry.file, lastUsed: entry.lastUsed)
            facets[entry.file.path] = built
            largeItems[built.kind, default: []].append(item(entry.file, category: "large.\(built.kind.rawValue)",
                                                            risk: .review, lastUsed: built.lastAccess))
        }

        var duplicateItems: [FileKind: [ScanItem]] = [:]
        for group in duplicates.groups {
            let ordered = group.copies.sorted(by: KeepPolicy.keepFirst)
            let kind = FileTypes.kind(ofName: ordered[0].file.name)
            let category = "dupes.\(kind.rawValue)"
            for (index, copy) in ordered.enumerated() {
                facets[copy.file.path] = facets[copy.file.path] ?? facet(copy.file)
                // Keep the oldest; never preselect inside ~/Pictures, ~/Documents or a code project.
                let preselect = index > 0 && reason(copy.file.path) == nil
                duplicateItems[kind, default: []].append(item(copy.file, category: category,
                                                              risk: preselect ? .safe : .review, lastUsed: copy.created))
            }
            let newest = ordered.map { max($0.created, $0.file.modified) }.max() ?? .distantPast
            sets.append(ClutterSet(
                id: "dupes:" + ordered[0].file.path, kind: .duplicates, category: category,
                members: ordered.map(\.file.path), newest: newest,
                reclaimable: ordered.dropFirst().reduce(0) { $0 + $1.file.allocatedSize },
                title: "\(ordered[0].file.name) · \(ordered.count) copies"))
        }
        let unchecked = duplicates.unchecked.map { file -> ScanItem in
            facets[file.path] = facets[file.path] ?? facet(file)
            var scanItem = item(file, category: ClutterCatalog.unchecked.id, risk: .review, lastUsed: file.modified,
                                canTrash: false)
            scanItem.detail = "In iCloud · \(context.displayFolder(of: file.path))"
            return scanItem
        }

        var similarItems: [ScanItem] = []
        for group in similar.groups {
            let paths = group.images.map(\.file.path)
            for image in group.images {
                facets[image.file.path] = facets[image.file.path] ?? facet(image.file)
                similarItems.append(item(image.file, category: ClutterCatalog.similarImages.id, risk: .review,
                                         lastUsed: image.file.modified))
            }
            let newest = group.images.map { max(Self.created($0.file.path) ?? .distantPast, $0.file.modified) }.max()
            sets.append(ClutterSet(
                id: "similar:" + paths[0], kind: .similarImages, category: ClutterCatalog.similarImages.id,
                members: paths, newest: newest ?? .distantPast,
                reclaimable: group.images.dropFirst().reduce(0) { $0 + $1.file.allocatedSize },
                title: "\(group.images[0].file.name) · \(group.images.count) similar"))
        }

        let permission: PermissionNeed? = PathUtils.isPermissionError(inventory.rootError) ? .fullDiskAccess : nil
        var categories: [CategoryResult] = []
        for kind in FileKind.allCases {
            categories.append(CategoryResult(info: ClutterCatalog.largeCategory(kind), items: largeItems[kind] ?? [],
                                             needsPermission: permission))
        }
        for kind in FileKind.allCases {
            categories.append(CategoryResult(info: ClutterCatalog.duplicateCategory(kind), items: duplicateItems[kind] ?? [],
                                             needsPermission: permission))
        }
        if !unchecked.isEmpty { categories.append(CategoryResult(info: ClutterCatalog.unchecked, items: unchecked)) }
        categories.append(CategoryResult(info: ClutterCatalog.similarImages, items: similarItems, needsPermission: permission))
        categories += downloads.included ? downloads.categories : []
        if context.options.includeEmpties {
            categories += EmptyFolders.categories(inventory, context: context, needsPermission: permission)
        }

        let result = ModuleResult(module: .myClutter, categories: categories, startedAt: started, finishedAt: Date(),
                                  wasCancelled: context.progress.isCancelled)
        facets.merge(downloads.facets) { walk, _ in walk }
        stats.buildSeconds = Date().timeIntervalSince(buildStarted)
        stats.guardSeconds = context.guardTally.value
        return ClutterReport(result: result, facets: facets, sets: sets, stats: stats, target: context.targetURL,
                             includesDownloads: downloads.included)
    }

    /// Spotlight first: its hits supply the list and last-used dates. The walk (which the duplicate
    /// finder needs anyway) adds what Spotlight doesn't index, and is the whole list when Spotlight
    /// returns nothing or is off for the volume.
    func largeAndOld(_ inventory: ClutterInventory, _ spotlight: SpotlightOutcome) -> ([LargeEntry], SpotlightUse, Bool) {
        let minimum = context.options.largeMinimum
        func isLarge(_ file: ClutterFile) -> Bool { (file.isDataless ? file.logicalSize : file.allocatedSize) >= minimum }
        var byPath: [String: LargeEntry] = [:]
        var use = SpotlightUse.off
        if case .hits(let hits) = spotlight {
            let eligible = hits.filter { context.isEligible(spotlightPath: $0.path) }
            use = eligible.isEmpty ? .empty : .used(hits: eligible.count)
            for hit in eligible {
                guard let file = Self.statFile(hit.path), !file.isPackage, isLarge(file) else { continue }
                byPath[hit.path] = LargeEntry(file: file, lastUsed: hit.lastUsed)
            }
            // Packages are measured by the walk; Spotlight only adds their last-used date.
            let lastUsed = Dictionary(eligible.map { ($0.path, $0.lastUsed) }, uniquingKeysWith: { first, _ in first })
            for unit in inventory.packages where isLarge(unit) {
                byPath[unit.path] = LargeEntry(file: unit, lastUsed: lastUsed[unit.path] ?? nil)
            }
        } else if case .unavailable(let reason) = spotlight, reason != "off" {
            use = .unavailable(reason)
        }
        for file in inventory.files + inventory.packages where isLarge(file) && byPath[file.path] == nil {
            byPath[file.path] = LargeEntry(file: file, lastUsed: nil)
        }
        let sorted = byPath.values.sorted { ($0.file.allocatedSize, $0.file.path) > ($1.file.allocatedSize, $1.file.path) }
        let limit = context.options.maxLargeItems
        return (Array(sorted.prefix(limit)), use, sorted.count > limit)
    }

    /// A Spotlight hit re-checked against the file system (Spotlight's index can be stale).
    static func statFile(_ path: String) -> ClutterFile? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let type = info.st_mode & S_IFMT
        let isDataless = info.st_flags & UInt32(SF_DATALESS) != 0
        guard type == S_IFREG || (type == S_IFDIR && FileTypes.isPackage(directoryName: (path as NSString).lastPathComponent))
        else { return nil }
        return ClutterFile(path: path, allocatedSize: isDataless ? 0 : Int64(info.st_blocks) * 512,
                           logicalSize: Int64(info.st_size),
                           modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)),
                           accessed: Date(timeIntervalSince1970: TimeInterval(info.st_atimespec.tv_sec)),
                           device: info.st_dev, inode: info.st_ino, isDataless: isDataless, isPackage: type == S_IFDIR)
    }

    static func created(_ path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.st_birthtimespec.tv_sec))
    }

    static func missingTarget(_ target: URL, started: Date) -> ClutterReport {
        let note = "The folder \(target.path) couldn't be found."
        let categories = [ClutterCatalog.largeCategory(.other), ClutterCatalog.duplicateCategory(.other),
                          ClutterCatalog.similarImages].map { CategoryResult(info: $0, note: note) }
        return ClutterReport(result: ModuleResult(module: .myClutter, categories: categories, startedAt: started,
                                                  finishedAt: Date()),
                             facets: [:], sets: [], stats: ClutterStats(), target: target, includesDownloads: false)
    }
}
