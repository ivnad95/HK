import Foundation

/// Every root-relative path the app touches goes through `Roots`.
///
/// In production `root` is `/` and `home` is the real home folder. Development builds (`HOUSEKEEPER_DEV`: debug,
/// tests, scripts/bundle-dev.sh) can re-base both into a fixture tree, from the `HK_ROOT` environment variable or
/// `Roots(fixture:)`, so `/Library/Caches` becomes `$HK_ROOT/Library/Caches` and `~` becomes `$HK_ROOT/Users/<name>`.
/// Release builds have no way to make such a root: `isOverridden` is always false there.
public struct Roots: Sendable, Equatable {
    public let root: URL
    public let home: URL
    public let isOverridden: Bool

    /// Real system roots.
    public static let system = Roots(
        root: URL(fileURLWithPath: "/"),
        home: FileManager.default.homeDirectoryForCurrentUser,
        isOverridden: false
    )

    init(root: URL, home: URL, isOverridden: Bool) {
        self.root = URL(fileURLWithPath: PathUtils.normalize(root.path), isDirectory: true)
        self.home = URL(fileURLWithPath: PathUtils.normalize(home.path), isDirectory: true)
        self.isOverridden = isOverridden
    }

#if HOUSEKEEPER_DEV
    /// A fixture root (development builds only). Home is the real home path re-based under `root`.
    public init(fixture root: URL) {
        let realHome = FileManager.default.homeDirectoryForCurrentUser.path
        self.init(
            root: root,
            home: root.appendingPathComponent(String(realHome.drop(while: { $0 == "/" }))),
            isOverridden: true
        )
    }

    /// Reads `HK_ROOT`; falls back to the real system.
    public static func fromEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) -> Roots {
        guard let value = env["HK_ROOT"], !value.isEmpty else { return .system }
        return Roots(fixture: URL(fileURLWithPath: value, isDirectory: true))
    }
#else
    /// Release builds always work on the real system; no environment variable is read.
    public static func fromEnvironment() -> Roots { .system }
#endif

    /// Maps an absolute path such as `/Library/Caches` into this root.
    public func path(_ absolute: String) -> URL {
        precondition(absolute.hasPrefix("/"), "Roots.path expects an absolute path")
        guard isOverridden else { return URL(fileURLWithPath: absolute) }
        let relative = String(absolute.drop(while: { $0 == "/" }))
        return relative.isEmpty ? root : root.appendingPathComponent(relative)
    }

    /// A path relative to the (possibly re-based) home folder, e.g. `Library/Logs`.
    public func home(_ relative: String) -> URL {
        relative.isEmpty ? home : home.appendingPathComponent(relative)
    }

    /// Maps an absolute path found in data (e.g. a launchd `Program`) into this root.
    public func mapped(_ absolute: String) -> URL { path(absolute) }

    /// Housekeeper's own data folder (settings, ledger, history). It keeps the internal name "Housekeeping"
    /// (the app's name before it became Housekeeper), so existing settings, Undo ledger and history carry over.
    public var appData: URL { home("Library/Application Support/Housekeeping") }
}

/// Identity of the running app, used to protect its own bundle and data.
public enum AppIdentity {
    /// Internal identifier: it predates the product name Housekeeper and stays, because macOS keys preferences,
    /// privacy permissions (Full Disk Access) and the helper's trust on it.
    public static let defaultBundleID = "app.housekeeping.mac"
    public static var bundleID: String { Bundle.main.bundleIdentifier ?? defaultBundleID }
    /// The app bundle when running from a `.app`; nil for `swift run` / tests.
    public static var bundleURL: URL? {
        let url = Bundle.main.bundleURL
        return url.pathExtension == "app" ? url : nil
    }
}
