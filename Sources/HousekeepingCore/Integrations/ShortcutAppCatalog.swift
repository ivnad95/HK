import Foundation

/// One installed app as Shortcuts sees it (the "App" parameter of Uninstall App).
public struct ShortcutApp: Sendable, Hashable, Identifiable {
    /// The bundle path: what the uninstaller lists the app under.
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let bundleID: String?
    /// Why the uninstaller won't remove it (Housekeeper itself, a read-only disk), or nil.
    public let lockReason: String?

    public init(url: URL, name: String, bundleID: String?, lockReason: String? = nil) {
        self.url = url
        self.name = name
        self.bundleID = bundleID
        self.lockReason = lockReason
    }
}

/// A quick, read-only list of the apps the uninstaller shows: the same folders and rules as
/// `AppLister`, without sizes, signatures or Spotlight, so the Shortcuts picker opens fast.
public struct ShortcutAppCatalog: Sendable {
    public let roots: Roots
    public var ownBundleID: String = AppIdentity.bundleID
    public var ownBundleURL: URL? = AppIdentity.bundleURL

    public init(roots: Roots) { self.roots = roots }

    public func list() -> [ShortcutApp] {
        var lister = AppLister(roots: roots)
        lister.ownBundleID = ownBundleID
        lister.ownBundleURL = ownBundleURL
        var apps: [ShortcutApp] = []
        var seen = Set<String>()
        func add(_ url: URL) {
            guard seen.insert(PathUtils.realPath(url.path) ?? url.path).inserted else { return }
            let bundleID = Self.bundleID(of: url)
            apps.append(ShortcutApp(url: url, name: url.deletingPathExtension().lastPathComponent, bundleID: bundleID,
                                     lockReason: lister.lockReason(url, bundleID: bundleID)))
        }
        for folder in lister.folders {
            switch DirectoryListing.list(folder) {
            case .failure(let error) where error.code == .ENOENT || error.code == .ENOTDIR:
                continue
            case .failure(let error):
                coreLog.error("app catalog can't list \(folder.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            case .success(let entries):
                for entry in entries where entry.isDirectory && !entry.isSymlink && !entry.name.hasPrefix(".") {
                    if AppLister.isAppName(entry.name) {
                        add(entry.url)
                    } else if case .success(let nested) = DirectoryListing.list(entry.url) {
                        for inner in nested where inner.isDirectory && !inner.isSymlink && AppLister.isAppName(inner.name) {
                            add(inner.url)
                        }
                    }
                }
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Apps whose name or bundle ID contains `query`; names that start with it come first.
    public static func search(_ query: String, in apps: [ShortcutApp]) -> [ShortcutApp] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return apps }
        let matches = apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || ($0.bundleID?.localizedCaseInsensitiveContains(query) ?? false)
        }
        let leading = matches.filter { $0.name.lowercased().hasPrefix(query.lowercased()) }
        return leading + matches.filter { !$0.name.lowercased().hasPrefix(query.lowercased()) }
    }

    static func bundleID(of app: URL) -> String? {
        let wrapped = app.appendingPathComponent("WrappedBundle/Info.plist")
        let plistURL = PathUtils.isDirectory(app.appendingPathComponent("Wrapper").path)
            ? wrapped : app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = plist["CFBundleIdentifier"] as? String, !id.isEmpty else { return nil }
        return id
    }
}
