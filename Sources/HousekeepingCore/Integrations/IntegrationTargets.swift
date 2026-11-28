import Darwin
import Foundation

/// The three Finder Services (SPEC §2.9 Finder integration). Each one only opens Housekeeper on a
/// folder or an app; none of them acts. Raw values are the `NSUserData` strings in the Info.plist
/// fragment `Resources/Info.d/20-services.plist` (a test keeps the two in step).
public enum FinderService: String, CaseIterable, Sendable {
    case spaceLens = "space-lens"
    case duplicates = "duplicates"
    case uninstall = "uninstall"

    /// The one Objective-C message every service sends (`NSMessage`): `handleFinderService:userData:error:`.
    public static let message = "handleFinderService"
    /// `NSPortName`: the app's name, which is also its executable name (`CFBundleExecutable`), the name AppKit
    /// registers `NSApp.servicesProvider` under.
    public static let portName = "Housekeeper"

    public enum Expects: Sendable { case folder, apps }

    public var expects: Expects { self == .uninstall ? .apps : .folder }

    /// The Services menu title (`NSMenuItem.default`).
    public var menuTitle: String {
        switch self {
        case .spaceLens: "Show in Space Lens"
        case .duplicates: "Find Duplicates in Housekeeper"
        case .uninstall: "Uninstall with Housekeeper"
        }
    }

    /// The uniform type Finder must send (`NSSendFileTypes`). App bundles aren't `public.folder`.
    public var sendFileType: String { expects == .apps ? "com.apple.application-bundle" : "public.folder" }
}

/// Why a folder or app handed over by Finder or Shortcuts was refused.
public enum IntegrationTargetError: Error, Equatable, Sendable, CustomStringConvertible {
    case nothingReceived
    case tooMany(Int)
    case missing(String)
    case permissionDenied(String)
    case notAFolder(String)
    case notAnApp(String)
#if HOUSEKEEPER_DEV
    /// Development builds under a fixture root: the item is outside it.
    case outsideDevelopmentRoot(String)
#endif
    /// Not one of the apps the uninstaller lists (Applications folders, one sub-folder deep).
    case notInApplications(String)
    /// A symlink to an app kept elsewhere (Safari's link into the system volume, for one).
    case linkedApp(String)

    public var description: String {
        switch self {
        case .nothingReceived: return "Nothing was received. Select a folder or an app in Finder first."
        case .tooMany(let count): return "\(count) folders were selected. Choose one folder at a time."
        case .missing(let path): return "\(Self.name(path)) can't be found. It may have been moved or renamed."
        case .permissionDenied(let path): return "macOS didn't allow Housekeeper to look at \(Self.name(path))."
        case .notAFolder(let path): return "\(Self.name(path)) isn't a folder."
        case .notAnApp(let path): return "\(Self.name(path)) isn't an app."
#if HOUSEKEEPER_DEV
        case .outsideDevelopmentRoot(let path):
            return "A development root is active, so only items inside it can be opened: \(path)"
#endif
        case .notInApplications(let path):
            return "\(Self.name(path)) isn't in an Applications folder. Housekeeper uninstalls apps from /Applications and ~/Applications only."
        case .linkedApp(let path):
            return "\(Self.name(path)) is a link to an app kept elsewhere, such as an app that is part of macOS. Housekeeper doesn't uninstall linked apps."
        }
    }

    private static func name(_ path: String) -> String { "“\((path as NSString).lastPathComponent)”" }
}

/// Apps handed over in one request: the ones the uninstaller can show, and the ones it can't.
public struct AppTargets: Equatable, Sendable {
    public var accepted: [URL]
    public var refused: [IntegrationTargetError]

    public init(accepted: [URL] = [], refused: [IntegrationTargetError] = []) {
        self.accepted = accepted
        self.refused = refused
    }
}

/// Turns pasteboard or Shortcuts URLs into targets the modules can open. Read-only: it only
/// resolves paths and reads file types. Symlinks are resolved first, and in development builds with `HK_ROOT` set
/// nothing outside the development root is accepted.
public struct IntegrationTargets: Sendable {
    public let roots: Roots

    public init(roots: Roots) { self.roots = roots }

    /// One folder (not a package such as `.app` or `.photoslibrary`) for Space Lens or My Clutter.
    /// Returns its resolved location, re-based onto `roots` so it displays like other paths.
    public func folder(from urls: [URL]) -> Result<URL, IntegrationTargetError> {
        let files = urls.filter { $0.isFileURL && !$0.path.isEmpty }
        guard !files.isEmpty else { return .failure(.nothingReceived) }
        guard files.count == 1 else { return .failure(.tooMany(files.count)) }
        let path = PathUtils.normalize(files[0].path)
        let real: String
        switch resolve(path) {
        case .success(let resolved): real = resolved
        case .failure(let error): return .failure(error)
        }
        guard PathUtils.isDirectory(real) else { return .failure(.notAFolder(path)) }
        if FileTypes.isPackage(directoryName: (real as NSString).lastPathComponent)
            || FileTypes.isPackage(directoryName: (path as NSString).lastPathComponent) {
            return .failure(.notAFolder(path))
        }
        return .success(URL(fileURLWithPath: rebased(real), isDirectory: true))
    }

    /// Apps for the uninstaller. Only apps it lists qualify: directly in `/Applications` or
    /// `~/Applications`, or one ordinary sub-folder down, and not a symlink (Safari's link into
    /// the system volume is refused as a linked app).
    public func apps(from urls: [URL]) -> AppTargets {
        let files = urls.filter { $0.isFileURL && !$0.path.isEmpty }
        guard !files.isEmpty else { return AppTargets(refused: [.nothingReceived]) }
        var result = AppTargets()
        var seen = Set<String>()
        for url in files {
            switch app(PathUtils.normalize(url.path)) {
            case .success(let app):
                if seen.insert(app.path).inserted { result.accepted.append(app) }
            case .failure(let error):
                result.refused.append(error)
            }
        }
        return result
    }

    private func app(_ path: String) -> Result<URL, IntegrationTargetError> {
        // The item's own location (a final symlink not followed) must exist and be a real directory.
        guard let location = PathUtils.location(path) else { return .failure(failure(for: path)) }
        let status = PathUtils.lstatError(location)
        guard status == 0 else {
            return .failure(PathUtils.isPermissionError(status) ? .permissionDenied(path) : .missing(path))
        }
#if HOUSEKEEPER_DEV
        if roots.isOverridden, !PathUtils.isInside(location, realRoot) { return .failure(.outsideDevelopmentRoot(path)) }
#endif
        let name = (location as NSString).lastPathComponent
        guard name.lowercased().hasSuffix(".app") else { return .failure(.notAnApp(path)) }
        if isSymlink(location) { return .failure(.linkedApp(path)) }
        guard PathUtils.isDirectory(location) else { return .failure(.notAnApp(path)) }
        guard isListedByUninstaller(location) else { return .failure(.notInApplications(path)) }
        return .success(URL(fileURLWithPath: rebased(location), isDirectory: true))
    }

    /// Mirrors `AppLister`: `<Applications>/X.app`, or `<Applications>/<folder>/X.app` where the
    /// folder isn't itself an app.
    private func isListedByUninstaller(_ location: String) -> Bool {
        for folder in AppLister(roots: roots).folders {
            guard let real = PathUtils.realPath(folder.path), PathUtils.isStrictlyInside(location, real) else { continue }
            let parts = location.dropFirst(real.count).split(separator: "/")
            switch parts.count {
            case 1: return true
            case 2: return !AppLister.isAppName(String(parts[0])) && !parts[0].hasPrefix(".")
            default: return false
            }
        }
        return false
    }

    /// `realpath`, with the reason when it fails, and (development builds) the development-root check.
    private func resolve(_ path: String) -> Result<String, IntegrationTargetError> {
        guard let real = PathUtils.realPath(path) else { return .failure(failure(for: path)) }
#if HOUSEKEEPER_DEV
        if roots.isOverridden, !PathUtils.isInside(real, realRoot) { return .failure(.outsideDevelopmentRoot(path)) }
#endif
        return .success(real)
    }

    /// A path that can't be resolved: blocked by permissions, or simply not there (a dangling link too).
    private func failure(for path: String) -> IntegrationTargetError {
        PathUtils.isPermissionError(PathUtils.lstatError(path)) ? .permissionDenied(path) : .missing(path)
    }

    private var realRoot: String { PathUtils.resolvePartially(roots.root.path) }

    /// A resolved path inside the development root, written under `roots.root` again (so
    /// `/private/tmp/…` reads `/tmp/…` like every other fixture path). Unchanged otherwise.
    private func rebased(_ real: String) -> String {
        guard roots.isOverridden, PathUtils.isInside(real, realRoot) else { return real }
        let rest = real.dropFirst(realRoot.count)
        return PathUtils.normalize(roots.root.path + "/" + rest)
    }

    private func isSymlink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }
}
