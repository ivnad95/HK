import Darwin
import Foundation

/// The user a request runs for (from the XPC connection) and their Trash, where root moves go.
public struct HelperRequester: Sendable, Equatable {
    public let uid: uid_t
    /// Real path of the home folder.
    public let home: URL
    public var trash: URL { home.appendingPathComponent(".Trash") }

    public init(uid: uid_t, home: URL) {
        self.uid = uid
        self.home = home
    }
}

/// What kind of items an allow-listed root holds; each kind has its own shape rule.
public enum HelperRootKind: String, Sendable, Equatable {
    /// Caches and logs: direct children only, files or folders.
    case files
    /// launchd plists: direct children, regular `.plist` files.
    case launchDaemons, launchAgents
    /// App bundles (`.app` folders), never something inside another app.
    case applications
}

/// The folders the helper may touch, and nothing else. Every path is mapped through `Roots`, so tests use fixtures.
public enum HelperAllowList {
    public static let entries: [(path: String, kind: HelperRootKind)] = [
        ("/Library/Caches", .files), ("/Library/Logs", .files), ("/private/var/log", .files),
        ("/Library/LaunchDaemons", .launchDaemons), ("/Library/LaunchAgents", .launchAgents),
        ("/Applications", .applications),
    ]

    /// The allow-listed root that `allowedRoot` names (after resolving it), or nil. A root whose own path contains a
    /// symlink is never used: the helper only works in the real folders.
    public static func root(for allowedRoot: String, roots: Roots) -> (path: String, kind: HelperRootKind)? {
        guard allowedRoot.hasPrefix("/"), let requested = PathUtils.realPath(PathUtils.normalize(allowedRoot)) else { return nil }
        for entry in entries {
            let expected = PathUtils.normalize(roots.path(entry.path).path)
            guard let real = PathUtils.realPath(expected), real == expected else { continue }
            if requested == real { return (real, entry.kind) }
        }
        return nil
    }

    /// True when this account can't move the item itself: someone else owns it (a sticky folder like /Library/Caches
    /// refuses that), or its folder isn't writable, or it is a folder that isn't writable (a move rewrites its `..`).
    public static func needsPrivilege(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        if info.st_uid != getuid() { return true }
        let parent = (path as NSString).deletingLastPathComponent
        if access(parent, W_OK) != 0 { return true }
        return (info.st_mode & S_IFMT) == S_IFDIR && access(path, W_OK) != 0
    }
}

public struct HelperRefusal: Error, Sendable, Equatable, CustomStringConvertible {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
    public var description: String { reason }
}

/// A move the validator accepted: the item's real location (a final symlink is not followed) inside a real root.
public struct HelperMovePlan: Sendable, Equatable {
    public let location: String
    public let root: String
    public let kind: HelperRootKind
    public var parent: String { (location as NSString).deletingLastPathComponent }
    public var name: String { (location as NSString).lastPathComponent }
}

/// A put-back the validator accepted: a direct child of the requester's Trash, back to a free spot in a real root.
public struct HelperRestorePlan: Sendable, Equatable {
    public let trashed: String
    public let destination: String
    public let root: String
    public let kind: HelperRootKind
}

/// What the executor is allowed to do after validation. Commands are built here from the closed operation, never
/// from client strings other than a validated ID, SSID or label.
public enum ValidatedOperation: Sendable, Equatable {
    case move(HelperMovePlan)
    case restore(HelperRestorePlan)
    case run([SystemCommand])
    /// The device is looked up by the helper itself.
    case removeWiFi(ssid: String)
    case bootoutAndTrash(target: String, plan: HelperMovePlan)
}

/// The exact commands the helper runs. `MaintenancePlanner` and `PackageReceipts` build the same argv for the
/// password-prompt path; a test keeps them identical.
public enum HelperCommands {
    public static let flushDNS = [SystemCommand("/usr/bin/dscacheutil", ["-flushcache"]),
                                  SystemCommand("/usr/bin/killall", ["-HUP", "mDNSResponder"])]
    public static let reindexSpotlight = [SystemCommand("/usr/bin/mdutil", ["-E", "/"])]
    public static let purgeMemory = [SystemCommand("/usr/sbin/purge", [])]
    public static func forget(_ packageID: String) -> SystemCommand {
        SystemCommand(PackageReceipts.pkgutil, ["--forget", packageID])
    }
    public static func thin(_ bytes: Int64) -> SystemCommand {
        SystemCommand("/usr/bin/tmutil", ["thinlocalsnapshots", "/", String(bytes), "4"])
    }
    public static func removeWiFi(device: String, ssid: String) -> SystemCommand {
        SystemCommand(WiFiScanner.networksetup, ["-removepreferredwirelessnetwork", device, ssid])
    }
    public static func bootout(_ target: String) -> SystemCommand { SystemCommand("/bin/launchctl", ["bootout", target]) }
}

/// Strict checks for the few strings a request may carry besides paths.
public enum HelperValidation {
    /// launchd labels: reverse-DNS characters only, starting with a letter or digit, no `..`.
    public static func isValidLabel(_ label: String) -> Bool {
        guard let first = label.first, first.isASCII, first.isLetter || first.isNumber,
              label.count <= 255, !label.contains("..") else { return false }
        return label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }

    /// Third-party receipts only, in `PackageReceipts`' allowlisted shape.
    public static func isValidReceipt(_ id: String) -> Bool {
        PackageReceipts.isValidPackageID(id) && !ComponentMatcher.isAppleNamespace(id)
    }

    /// 1–32 bytes of UTF-8 (the 802.11 limit), no control characters, not starting with `-`.
    public static func isValidSSID(_ ssid: String) -> Bool {
        guard (1...32).contains(ssid.utf8.count), !ssid.hasPrefix("-") else { return false }
        return !ssid.unicodeScalars.contains { $0.value == 0 || $0.properties.generalCategory == .control }
    }

    public static func isValidThinAmount(_ bytes: Int64) -> Bool { bytes > 0 && bytes <= MaintenancePlanner.thinEverything }

    static func isApp(_ name: String) -> Bool { name.lowercased().hasSuffix(".app") && name.count > 4 }
    static func fileType(_ path: String) -> mode_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }
}
