import Darwin
import Foundation

/// The installed-app list for the uninstaller.
public struct AppListing: Sendable {
    public var apps: [AppRecord]
    /// Applications folders that exist but couldn't be read.
    public var unreadableFolders: [URL]

    public init(apps: [AppRecord], unreadableFolders: [URL] = []) {
        self.apps = apps
        self.unreadableFolders = unreadableFolders
    }
}

/// Lists apps in `/Applications` and `~/Applications` (plus one level of sub-folders, such as
/// Utilities or a vendor folder). Read-only. Symlinked apps (Safari points into the system
/// volume) are skipped, and `/System/Applications` is never listed.
public struct AppLister: Sendable {
    public enum Sizing: Sendable {
        /// Walk every bundle (exact, slower on big apps).
        case walk
        /// Use Spotlight's allocated size when it has one; walk the rest.
        case spotlightThenWalk
    }

    public let roots: Roots
    public var sizing: Sizing = .spotlightThenWalk
    public var ownBundleID: String = AppIdentity.bundleID
    public var ownBundleURL: URL? = AppIdentity.bundleURL

    public init(roots: Roots) { self.roots = roots }

    public var folders: [URL] { [roots.path("/Applications"), roots.home("Applications")] }

    public func list(progress: ScanProgress? = nil) -> AppListing {
        var candidates: [(url: URL, root: URL)] = []
        var unreadable: [URL] = []
        var seen = Set<String>()
        func add(_ url: URL, _ root: URL) {
            if seen.insert(PathUtils.realPath(url.path) ?? url.path).inserted { candidates.append((url, root)) }
        }
        for folder in folders {
            switch DirectoryListing.list(folder) {
            case .failure(let error) where error.code == .ENOENT || error.code == .ENOTDIR:
                continue
            case .failure(let error):
                coreLog.error("can't list \(folder.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                unreadable.append(folder)
            case .success(let entries):
                for entry in entries where entry.isDirectory && !entry.isSymlink && !entry.name.hasPrefix(".") {
                    if Self.isAppName(entry.name) {
                        add(entry.url, folder)
                    } else if case .success(let nested) = DirectoryListing.list(entry.url) {
                        for inner in nested where inner.isDirectory && !inner.isSymlink && Self.isAppName(inner.name) {
                            add(inner.url, folder)
                        }
                    }
                }
            }
        }

        let found = candidates
        let slots = Slots<AppRecord>(count: found.count)
        DispatchQueue.concurrentPerform(iterations: found.count) { index in
            let candidate = found[index]
            progress?.record(path: candidate.url.path, items: 1)
            slots[index] = readRecord(candidate.url, root: candidate.root)
        }
        var apps = slots.values.compactMap { $0 }

        // Sizes: Spotlight's figure when it has one, one parallel walk for the rest.
        var toWalk: [Int] = []
        for index in apps.indices where apps[index].allocatedSize == 0 { toWalk.append(index) }
        if !toWalk.isEmpty {
            let totals = FileWalker(progress: progress).measure(toWalk.map { apps[$0].url })
            for (index, total) in zip(toWalk, totals) { apps[index].allocatedSize = total.allocated }
        }
        apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return AppListing(apps: apps, unreadableFolders: unreadable)
    }

    static func isAppName(_ name: String) -> Bool { name.lowercased().hasSuffix(".app") }

    /// Reads one bundle. Never fails: a bundle without a readable Info.plist is still listed.
    public func readRecord(_ url: URL, root: URL) -> AppRecord {
        let wrapper = url.appendingPathComponent("Wrapper")
        let isWrappedIOSApp = PathUtils.isDirectory(wrapper.path)
        let plistURL = isWrappedIOSApp ? url.appendingPathComponent("WrappedBundle/Info.plist")
                                       : url.appendingPathComponent("Contents/Info.plist")
        let plist = (try? Data(contentsOf: plistURL))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
        let bundleID = (plist["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let receipt = isWrappedIOSApp ? wrapper.appendingPathComponent("iTunesMetadata.plist")
                                      : url.appendingPathComponent("Contents/_MASReceipt/receipt")
        let spotlight = SpotlightAppAttributes.read(url)
        let birth = Self.birthDate(url.path)
        let components = BundleComponents.read(url, bundleID: bundleID, plist: plist)
        return AppRecord(
            url: url, allowedRoot: root,
            name: url.deletingPathExtension().lastPathComponent,
            bundleID: bundleID,
            version: plist["CFBundleShortVersionString"] as? String,
            build: plist["CFBundleVersion"] as? String,
            bundleName: (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String),
            executableName: plist["CFBundleExecutable"] as? String,
            sparkleFeed: (plist["SUFeedURL"] as? String).flatMap(Self.feedURL),
            isAppStore: PathUtils.lstatError(receipt.path) == 0,
            copyright: plist["NSHumanReadableCopyright"] as? String,
            signing: CodeSigning.read(url),
            allocatedSize: sizing == .spotlightThenWalk ? (spotlight.physicalSize ?? 0) : 0,
            lastUsed: spotlight.lastUsed,
            dateAdded: spotlight.dateAdded ?? birth,
            lockReason: lockReason(url, bundleID: bundleID),
            needsOwnerRights: access(url.path, W_OK) != 0 || access(url.deletingLastPathComponent().path, W_OK) != 0,
            shortName: plist["CFBundleName"] as? String,
            componentIdentifiers: components.identifiers, helperLabels: components.helperLabels)
    }

    func lockReason(_ url: URL, bundleID: String?) -> String? {
        let real = PathUtils.realPath(url.path) ?? url.path
        if let bundleID, bundleID.caseInsensitiveCompare(ownBundleID) == .orderedSame { return "This is HouseKeeper" }
        if let own = ownBundleURL, PathUtils.realPath(own.path) == real { return "This is HouseKeeper" }
        if PathUtils.isInside(real, "/System") { return "Part of macOS" }
        var info = statfs()
        if statfs(real, &info) == 0, info.f_flags & UInt32(MNT_RDONLY) != 0 { return "On a read-only disk" }
        return nil
    }

    /// Feed URLs are fetched only later, on the user's click. `file:` is kept so fixtures work offline;
    /// the update checker refuses it outside a development root.
    static func feedURL(_ string: String) -> URL? {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["https", "http", "file"].contains(scheme) else { return nil }
        return url
    }

    static func birthDate(_ path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.st_birthtimespec.tv_sec))
    }
}

/// Fixed-size result slots written from `concurrentPerform` workers.
final class Slots<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Value?]

    init(count: Int) { storage = Array(repeating: nil, count: count) }

    subscript(index: Int) -> Value? {
        get { lock.withLock { storage[index] } }
        set { lock.withLock { storage[index] = newValue } }
    }

    var values: [Value?] { lock.withLock { storage } }
}

extension AppLister {
    /// Exact allocated sizes from one parallel walk. The list first shows Spotlight's figure
    /// (instant, but it can lag behind an app update); this refines it in the background.
    public static func measured(_ apps: [AppRecord], progress: ScanProgress? = nil) -> [AppRecord] {
        let totals = FileWalker(progress: progress).measure(apps.map(\.url))
        return zip(apps, totals).map { app, total in
            var app = app
            if total.rootError == 0 { app.allocatedSize = total.allocated }
            return app
        }
    }
}
