import Foundation

/// How each Smart Care part is scanned. `live` reuses the module scanners (read-only); tests
/// replace single parts with stubs.
public struct SmartCareSources: Sendable {
    /// Scans one part. Gets the ignore rules for the part's module and the shared progress.
    public typealias Source = @Sendable (_ ignore: [IgnoreRule], _ progress: ScanProgress) async -> SmartCarePartResult

    public var cleanup: Source
    public var duplicates: Source
    public var leftovers: Source
    public var privacy: Source
    public var startup: Source

    public init(cleanup: @escaping Source, duplicates: @escaping Source, leftovers: @escaping Source,
                privacy: @escaping Source, startup: @escaping Source) {
        self.cleanup = cleanup
        self.duplicates = duplicates
        self.leftovers = leftovers
        self.privacy = privacy
        self.startup = startup
    }

    public func source(for part: SmartCarePart) -> Source {
        switch part {
        case .cleanup: cleanup
        case .duplicates: duplicates
        case .leftovers: leftovers
        case .privacy: privacy
        case .startup: startup
        }
    }

    /// The module scanners.
    /// - Parameters:
    ///   - commands: for `hdiutil info` (mounted installers), as Applications uses it.
    ///   - reader: read-only commands for Protection and Performance (a fixture runner under HK_ROOT).
    ///   - isInstalledElsewhere: Launch Services lookup for leftovers (always false in fixtures).
    ///   - cleanupOptions: M18, the app's shared Cleanup options (helper, Full Disk Access, open apps).
    public static func live(roots: Roots, commands: any CommandRunning, reader: any CommandRunning,
                            isInstalledElsewhere: @escaping @Sendable (String) -> Bool = { _ in false },
                            duplicateOptions: ClutterOptions = .duplicatesOnly,
                            cleanupOptions: @escaping @Sendable () async -> CleanupOptions = { CleanupOptions() },
                            memo: ContentMemo? = nil)
        -> SmartCareSources {
        SmartCareSources(
            cleanup: { ignore, progress in
                let options = await cleanupOptions()
                let result = await CleanupScanner(roots: roots, ignore: ignore, options: options,
                                                  skipping: CleanupScanner.reviewOnlySlow).scan(progress: progress)
                return SmartCarePartResult(categories: result.categories,
                                           needsFullDiskAccess: needsAccess(result.categories))
            },
            duplicates: { ignore, progress in
                var scanner = ClutterScanner(roots: roots, target: roots.home, ignore: ignore, options: duplicateOptions)
                scanner.memo = memo
                let report = await scanner.scan(progress: progress)
                memo?.saveInBackground() // after the scan, into the app's own data, without holding up the result
                return duplicatesPart(report)
            },
            leftovers: { ignore, progress in
                let scanner = LeftoversScanner(roots: roots, runner: commands, ignore: ignore,
                                               isInstalledElsewhere: isInstalledElsewhere)
                let result = await scanner.scan(progress: progress)
                return SmartCarePartResult(categories: result.categories,
                                           needsFullDiskAccess: needsAccess(result.categories))
            },
            privacy: { ignore, progress in
                // Wi-Fi details aren't needed here, so CoreWLAN is never asked.
                let scanner = ProtectionScanner(roots: roots, runner: reader, ignore: ignore, wifiSecurities: { _ in nil })
                let report = await scanner.scan(progress: progress)
                return SmartCarePartResult(privacy: PrivacyInsight(report.browsers),
                                           needsFullDiskAccess: report.browsers.contains(where: \.needsFullDiskAccess))
            },
            startup: { ignore, progress in
                let report = await PerformanceScanner(roots: roots, runner: reader, ignore: ignore).scan(progress: progress)
                return SmartCarePartResult(startup: StartupInsight(report.launchItems),
                                           needsFullDiskAccess: !report.launchItems.deniedFolders.isEmpty)
            })
    }

    static func needsAccess(_ categories: [CategoryResult]) -> Bool {
        categories.contains { $0.needsPermission == .fullDiskAccess }
    }

    /// My Clutter's duplicate lens only. Each copy is labelled with its set, so the shared review
    /// (which groups items by owner) shows the copies of one file together.
    static func duplicatesPart(_ report: ClutterReport) -> SmartCarePartResult {
        let sets = report.sets.filter { $0.kind == .duplicates }
        var setTitle: [String: String] = [:]
        for set in sets { for member in set.members { setTitle[member] = set.title } }
        var categories = report.result.categories.filter { $0.info.group.id == ClutterCatalog.duplicates.id }
        for index in categories.indices {
            for item in categories[index].items.indices {
                let id = categories[index].items[item].id
                if let title = setTitle[id] { categories[index].items[item].ownerName = title }
            }
        }
        return SmartCarePartResult(categories: categories, sets: sets, needsFullDiskAccess: needsAccess(categories))
    }
}

extension ClutterOptions {
    /// Duplicates only: no Spotlight query, no large-file list, no image fingerprints.
    public static var duplicatesOnly: ClutterOptions {
        var options = ClutterOptions()
        options.useSpotlight = false
        options.largeMinimum = .max
        options.maxLargeItems = 0
        options.imageMinimum = .max
        options.maxImages = 0
        options.includeDownloads = false
        options.includeEmpties = false
        return options
    }
}
