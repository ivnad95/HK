import Darwin
import Foundation

public enum PathGuardError: Error, Equatable, Sendable, CustomStringConvertible {
    case notFound(String)
    case allowedRootUnavailable(String)
    case outsideAllowedRoot(String)
    case isAllowedRoot(String)
    case denied(path: String, rule: String)

    public var description: String {
        switch self {
        case .notFound(let p): "Not found: \(p)"
        case .allowedRootUnavailable(let p): "Allowed folder is missing: \(p)"
        case .outsideAllowedRoot(let p): "Outside the folder this action may touch: \(p)"
        case .isAllowedRoot(let p): "Refusing to act on the category folder itself: \(p)"
        case .denied(let p, let rule): "Protected location (\(rule)): \(p)"
        }
    }
}

/// The single gate every action passes through before touching the file system.
///
/// 1. Symlinks are resolved first: both the item's real location and (for a link) its target
///    must be strictly inside the category's allowed root.
/// 2. A fixed deny list is always enforced, whether the path is inside, equal to, or an
///    ancestor of a protected location.
public struct PathGuard: Sendable {
    struct Rule: Sendable {
        let name: String
        let path: String // resolved, absolute
        /// A path component that lifts the rule (Mail Downloads inside ~/Library/Mail).
        let exceptComponent: String?
        /// M26 P4: `path.lowercased()` once, and whether it is ASCII (then a deny test is a byte comparison).
        let folded: String
        let isASCII: Bool

        init(name: String, path: String, exceptComponent: String?) {
            self.name = name
            self.path = path
            self.exceptComponent = exceptComponent
            folded = path.lowercased()
            isASCII = PathUtils.isASCII(folded)
        }
    }

    let rules: [Rule]
    public let roots: Roots

    public init(roots: Roots, appBundle: URL? = AppIdentity.bundleURL, bundleID: String = AppIdentity.bundleID) {
        self.roots = roots
        var rules: [Rule] = []
        func add(_ name: String, _ url: URL, except: String? = nil) {
            rules.append(Rule(name: name, path: PathUtils.resolvePartially(url.path), exceptComponent: except))
        }
        // System locations: both the re-based fixture path and the real path are denied.
        for system in ["/System", "/usr", "/bin", "/sbin", "/private/var/db"] {
            add(system, roots.path(system))
            add(system, URL(fileURLWithPath: system))
        }
        let homeRules: [(String, String, String?)] = [
            ("~/Library/Keychains", "Library/Keychains", nil),
            ("~/Library/Mobile Documents", "Library/Mobile Documents", nil),
            ("~/Library/Messages", "Library/Messages", nil),
            ("~/Library/Mail", "Library/Mail", "Mail Downloads"),
        ]
        for (name, relative, except) in homeRules {
            add(name, roots.home(relative), except: except)
            add(name, Roots.system.home(relative), except: except)
        }
        // Housekeeper's own bundle and data. The rule names are shown to the user; the paths keep the internal
        // names (bundle ID app.housekeeping.mac, data folder "Housekeeping"), see Roots.appData and AppIdentity.
        if let appBundle { add("HouseKeeper app", appBundle) }
        add("HouseKeeper data", roots.appData)
        add("HouseKeeper data", roots.home("Library/Caches/\(bundleID)"))
        add("HouseKeeper data", roots.home("Library/Preferences/\(bundleID).plist"))
        add("HouseKeeper data", roots.home("Library/HTTPStorages/\(bundleID)"))
        add("HouseKeeper data", roots.home("Library/Saved Application State/\(bundleID).savedState"))
        self.rules = rules
    }

    /// Validates `url` for an action confined to `allowedRoot`. Returns the item's real location.
    ///
    /// - Parameter checkDescendants: also walk a folder to make sure it holds no protected
    ///   package (`*.photoslibrary`). Always on for actions; scans may skip it.
    @discardableResult
    public func validate(_ url: URL, within allowedRoot: URL, checkDescendants: Bool = true) throws(PathGuardError) -> URL {
        guard let root = PathUtils.realPath(allowedRoot.path) else {
            throw .allowedRootUnavailable(allowedRoot.path)
        }
        return try validate(url, withinReal: root, checkDescendants: checkDescendants)
    }

    /// `validate` with the allowed root already resolved by `PathUtils.realPath` (M26 P4: a batch of checks against
    /// one root resolves it once). Same checks, same order, same verdicts.
    func validate(_ url: URL, withinReal root: String, checkDescendants: Bool) throws(PathGuardError) -> URL {
        let logical = PathUtils.normalize(url.path)
        guard let location = PathUtils.location(logical), PathUtils.lstatError(location) == 0 else {
            throw .notFound(logical)
        }
        // Follows a final symlink; a dangling link has no verifiable target, so it is refused.
        guard let target = PathUtils.realPath(location) else { throw .notFound(logical) }

        for path in [logical, location, target] { try checkDenyRules(path) }

        for path in [location, target] {
            if path == root { throw .isAllowedRoot(path) }
            guard PathUtils.isStrictlyInside(path, root) else { throw .outsideAllowedRoot(path) }
        }

        if checkDescendants, PathUtils.isDirectory(target) {
            switch FileWalker.searchDirectories(in: URL(fileURLWithPath: target), where: Self.isPhotosLibrary) {
            case .found: throw .denied(path: logical, rule: "contains a Photos library")
            case .incomplete: throw .denied(path: logical, rule: "could not check every folder for protected libraries")
            case .clear: break
            }
        }
        return URL(fileURLWithPath: location)
    }

    /// Non-throwing convenience for scanners deciding what to list as actionable.
    public func allows(_ url: URL, within allowedRoot: URL) -> Bool {
        (try? validate(url, within: allowedRoot, checkDescendants: false)) != nil
    }

    /// `allows` against a root already resolved by `PathUtils.realPath`.
    func allows(_ url: URL, withinReal root: String) -> Bool {
        (try? validate(url, withinReal: root, checkDescendants: false)) != nil
    }

    func checkDenyRules(_ path: String, includeAncestors: Bool = true) throws(PathGuardError) {
        // M26 P4: the candidate is lowercased once per pass, not twice per rule.
        let folded = path.lowercased()
        // A component ending in ".photoslibrary": the suffix is followed by a separator or ends the path.
        if folded.hasSuffix(".photoslibrary") || folded.contains(".photoslibrary/") {
            throw .denied(path: path, rule: "*.photoslibrary")
        }
        let ascii = PathUtils.isASCII(folded)
        for rule in rules {
            let bothASCII = ascii && rule.isASCII
            // An ancestor of a protected location would take it along.
            if includeAncestors, PathUtils.isInsideFolded(rule.folded, folded, bothASCII: bothASCII) {
                throw .denied(path: path, rule: rule.name)
            }
            if PathUtils.isInsideFolded(folded, rule.folded, bothASCII: bothASCII) {
                if let except = rule.exceptComponent {
                    let remainder = path.dropFirst(rule.path.count).split(separator: "/")
                    if remainder.contains(where: { $0.caseInsensitiveCompare(except) == .orderedSame }) { continue }
                }
                throw .denied(path: path, rule: rule.name)
            }
        }
    }

    static let isPhotosLibrary: @Sendable (String) -> Bool = { $0.lowercased().hasSuffix(".photoslibrary") }
}

extension PathUtils {
    static func isDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }
}
