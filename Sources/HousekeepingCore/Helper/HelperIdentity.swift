import Foundation

/// The helper's launchd names, derived from the bundle ID of the app it ships in, so each flavour of Housekeeper has
/// its own helper and the two never answer for each other:
/// - `app.housekeeping.mac` → `app.housekeeping.helper`;
/// - `app.housekeeping.mac.dev` → `app.housekeeping.helper.dev` (any `.suffix` carries over the same way).
///
/// The label is also the Mach service name and, with `.plist`, the launchd file in `Contents/Library/LaunchDaemons/`.
/// `scripts/bundle.d/10-helper.sh` writes that file with the same rule from the bundle ID it packages, and the helper
/// derives its own names from the app bundle it runs from. Any other bundle ID has no helper.
public struct HelperIdentity: Sendable, Equatable, CustomStringConvertible {
    public static let appPrefix = "app.housekeeping.mac"
    public static let helperPrefix = "app.housekeeping.helper"

    /// The app's bundle ID; also the code-signing identifier the helper requires of its client.
    public let appBundleID: String
    /// launchd label and Mach service.
    public let label: String

    public init?(appBundleID: String) {
        guard appBundleID.hasPrefix(Self.appPrefix) else { return nil }
        let suffix = appBundleID.dropFirst(Self.appPrefix.count)
        guard suffix.isEmpty || (suffix.first == "." && Self.isPlainSuffix(suffix.dropFirst())) else { return nil }
        self.appBundleID = appBundleID
        label = Self.helperPrefix + suffix
    }

    public var machServiceName: String { label }
    /// `SMAppService.daemon(plistName:)`.
    public var plistName: String { label + ".plist" }
    /// The helper binary's code-signing identifier (its embedded Info.plist); the same in every flavour, because the
    /// requirements also pin the Team ID (Developer ID) or the exact build (ad hoc).
    public var helperCodeIdentifier: String { HelperConstants.helperIdentifier }
    public var description: String { "\(appBundleID) → \(label)" }

    public static let production = HelperIdentity(appBundleID: AppIdentity.defaultBundleID)!
    /// This process's flavour; the production names for `swift run` and tests (whose bundle ID isn't Housekeeper's).
    public static var current: HelperIdentity { HelperIdentity(appBundleID: AppIdentity.bundleID) ?? .production }

    /// The flavour of the app bundle at `app`, from its Info.plist. The helper finds its own names this way.
    public static func of(appBundle app: URL) -> HelperIdentity? {
        HelperAppInfo.read(app)?.bundleID.flatMap(HelperIdentity.init(appBundleID:))
    }

    /// Dot-separated parts of letters, digits and `-`, none empty.
    static func isPlainSuffix(_ suffix: Substring) -> Bool {
        !suffix.isEmpty && suffix.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}

/// The two Info.plist values the helper reports about the app bundle it runs from (read without `Bundle`'s cache).
public struct HelperAppInfo: Sendable, Equatable {
    public let bundleID: String?
    /// `CFBundleVersion` (bundle.sh: the commit count).
    public let build: String?

    public init(bundleID: String?, build: String?) {
        self.bundleID = bundleID
        self.build = build
    }

    public static func read(_ app: URL) -> HelperAppInfo? {
        let url = app.appendingPathComponent("Contents/Info.plist")
        guard let data = HelperValidator.readSmall(url.path),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return HelperAppInfo(bundleID: plist["CFBundleIdentifier"] as? String, build: plist["CFBundleVersion"] as? String)
    }
}
