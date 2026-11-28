import Foundation

/// Where the update feed lives. Comes from `HKUpdateFeedURL` in Info.plist (empty by default, so a build
/// without a feed says "Not configured"). Only `https` is accepted. Development builds also accept a `file:`
/// feed inside the HK_ROOT fixture tree, so tests and screenshots work offline; release builds never do.
public enum ReleaseFeedLocation: Equatable, Sendable {
    case notConfigured
    case invalid(String)
    case remote(URL)
#if HOUSEKEEPER_DEV
    case local(URL)
#endif

    public static let infoKey = "HKUpdateFeedURL"

#if HOUSEKEEPER_DEV
    /// Development builds only: replaces the Info.plist value, honoured only while HK_ROOT re-bases every path.
    public static let developmentOverrideKey = "HK_UPDATE_FEED"

    public static func resolve(infoValue: Any?, environment: [String: String] = ProcessInfo.processInfo.environment,
                               roots: Roots) -> ReleaseFeedLocation {
        if roots.isOverridden, let override = environment[developmentOverrideKey], !override.isEmpty {
            return validate(override, roots: roots)
        }
        return resolveInfo(infoValue, roots: roots)
    }
#else
    public static func resolve(infoValue: Any?, roots: Roots) -> ReleaseFeedLocation {
        resolveInfo(infoValue, roots: roots)
    }
#endif

    private static func resolveInfo(_ infoValue: Any?, roots: Roots) -> ReleaseFeedLocation {
        guard let infoValue else { return .notConfigured }
        guard let text = infoValue as? String else { return .invalid("The update address in Info.plist isn't text.") }
        return validate(text, roots: roots)
    }

    public static func validate(_ text: String, roots: Roots) -> ReleaseFeedLocation {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .notConfigured }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
            return .invalid("The update address isn't a web address.")
        }
        switch scheme {
        case "https":
            do {
                return .remote(try ReleaseFeed.secureLink(trimmed, field: "address"))
            } catch {
                return .invalid("The update address \(Self.reason(error)).")
            }
        case "http":
            return .invalid("The update address must use HTTPS.")
#if HOUSEKEEPER_DEV
        case "file":
            guard let inside = localFile(url, roots: roots) else {
                return .invalid("Local update feeds are only read in development, inside the fixture folder.")
            }
            return .local(inside)
#endif
        default:
            return .invalid("The update address must use HTTPS.")
        }
    }

#if HOUSEKEEPER_DEV
    /// The feed file with symlinks resolved, if it stays inside the development root; nil otherwise.
    static func localFile(_ url: URL, roots: Roots) -> URL? {
        guard roots.isOverridden, url.isFileURL else { return nil }
        let root = PathUtils.realPath(roots.root.path) ?? roots.root.path
        let path = PathUtils.realPath(url.path) ?? PathUtils.resolvePartially(url.path)
        guard PathUtils.isStrictlyInside(path, root) else { return nil }
        return URL(fileURLWithPath: path)
    }
#endif

    /// The host shown next to the Download button and in Settings.
    public var host: String? {
        if case .remote(let url) = self { return url.host }
        return nil
    }

    private static func reason(_ error: ReleaseFeedError) -> String {
        if case .invalid(_, let reason) = error { return reason }
        return "isn't valid"
    }
}
