import Darwin
import Foundation
@testable import HousekeepingCore

/// Shared helpers for My Clutter tests. Everything happens inside a `Fixture` temp tree.
enum ClutterTest {
    static func random(_ count: Int) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, count) }
        return data
    }

    /// A scanner over the fixture with small thresholds and a stubbed Spotlight (no real queries).
    static func scanner(_ fixture: Fixture, target: URL? = nil, ignore: [IgnoreRule] = [],
                        spotlight: @escaping @Sendable (String, Int64) -> SpotlightOutcome = { _, _ in .hits([]) },
                        tweak: (inout ClutterOptions) -> Void = { _ in }) -> ClutterScanner {
        var options = ClutterOptions()
        options.largeMinimum = 1_000_000
        options.duplicateMinimum = 1
        options.imageMinimum = 1
        tweak(&options)
        var scanner = ClutterScanner(roots: fixture.roots, target: target, ignore: ignore, options: options)
        scanner.spotlight = spotlight
        return scanner
    }

    static func setDates(_ url: URL, created: Date, modified: Date? = nil) throws {
        try FileManager.default.setAttributes([.creationDate: created, .modificationDate: modified ?? created],
                                              ofItemAtPath: url.path)
    }

    static func daysAgo(_ days: Double) -> Date { Date().addingTimeInterval(-days * 86_400) }

    static func file(_ path: String, size: Int64 = 1_000, modified: Date = Date(), accessed: Date? = nil,
                     dataless: Bool = false, package: Bool = false, inode: UInt64 = 0) -> ClutterFile {
        ClutterFile(path: path, allocatedSize: dataless ? 0 : size, logicalSize: size, modified: modified,
                    accessed: accessed ?? modified, device: 1, inode: inode == 0 ? UInt64(abs(path.hashValue)) : inode,
                    isDataless: dataless, isPackage: package)
    }
}

/// Collects paths from a `@Sendable` callback.
final class PathRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    func add(_ path: String) { lock.withLock { recorded.append(path) } }
    var paths: [String] { lock.withLock { recorded } }
}

extension ClutterReport {
    func items(in categoryPrefix: String) -> [ScanItem] {
        result.categories.filter { $0.id.hasPrefix(categoryPrefix) }.flatMap(\.items)
    }

    var duplicateSets: [ClutterSet] { sets.filter { $0.kind == .duplicates } }
    var similarSets: [ClutterSet] { sets.filter { $0.kind == .similarImages } }
}
