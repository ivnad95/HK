import Foundation

/// Names shared by the app, the helper, the launchd plist and the bundle hook. They keep the internal name
/// "housekeeping" (from before the product was called Housekeeper): renaming them would orphan an installed helper
/// and break the code-signing requirements both sides check. The launchd names here are the production flavour's;
/// code that talks to launchd uses `HelperIdentity`, which derives them from the app's bundle ID (M14).
public enum HelperConstants {
    /// launchd label and Mach service of the privileged helper.
    public static let machServiceName = "app.housekeeping.helper"
    /// Code-signing identifier of the helper binary (embedded Info.plist, see `Sources/HousekeepingHelper/Info.plist`).
    public static let helperIdentifier = "app.housekeeping.helper"
    /// The only client the helper talks to.
    public static let appIdentifier = AppIdentity.defaultBundleID
    /// `SMAppService.daemon(plistName:)`; the file lives in `Contents/Library/LaunchDaemons/`.
    public static let plistName = "app.housekeeping.helper.plist"
    /// Relative to the app bundle (the plist's `BundleProgram`).
    public static let bundleProgram = "Contents/MacOS/HousekeepingHelper"
    public static let plistFolder = "Contents/Library/LaunchDaemons"
    /// Requests carry this; anything else is refused (except `status`, which reports the helper's own version so the
    /// app can say "needs reinstall"). 2: `status`, status-only connections (M14). 3: `purgeMemory` (M17).
    public static let protocolVersion = 3
}

/// The closed list of things the helper does as root. There is no remove, truncate or terminate:
/// files only ever move to the requesting user's Trash (invariant 2), and nothing is quit or killed.
public enum HelperOperation: Codable, Sendable, Hashable {
    /// Read-only: the helper's protocol version and build, and whether it takes requests from this client. No side
    /// effects; answered whatever the request's version, so a mismatch can be reported.
    case status
    /// Move one item, confined to an allow-listed root, to the requesting user's Trash.
    case moveToTrash(path: String, allowedRoot: String)
    /// Put back an item this helper moved (bound to the helper's own move record).
    case restore(trashed: String, original: String, allowedRoot: String)
    case flushDNS
    /// `/usr/sbin/purge`: drops the file cache macOS keeps in memory. No arguments, no paths.
    case purgeMemory
    case reindexSpotlight
    /// `launchctl bootout`, then the plist goes to the Trash (`/Library/LaunchDaemons` or `/Library/LaunchAgents`).
    case bootoutAndTrashLaunchDaemon(label: String, plist: String)
    case forgetPackageReceipt(id: String)
    case thinLocalSnapshots(bytes: Int64)
    case removeWiFiNetwork(ssid: String)

    /// Short name for logs and replies (never includes paths).
    public var name: String {
        switch self {
        case .status: "status"
        case .moveToTrash: "moveToTrash"
        case .restore: "restore"
        case .flushDNS: "flushDNS"
        case .purgeMemory: "purgeMemory"
        case .reindexSpotlight: "reindexSpotlight"
        case .bootoutAndTrashLaunchDaemon: "bootoutAndTrashLaunchDaemon"
        case .forgetPackageReceipt: "forgetPackageReceipt"
        case .thinLocalSnapshots: "thinLocalSnapshots"
        case .removeWiFiNetwork: "removeWiFiNetwork"
        }
    }
}

public struct HelperRequest: Codable, Sendable, Equatable {
    public let version: Int
    public let operation: HelperOperation

    public init(_ operation: HelperOperation, version: Int = HelperConstants.protocolVersion) {
        self.version = version
        self.operation = operation
    }
}

public struct HelperReply: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        case ok
        /// Validation refused the request; nothing was touched.
        case refused
        /// Validated, but the work failed (a command's status, a file-system error).
        case failed
    }

    public let status: Status
    public let message: String
    /// Moves: where the item now is in the Trash, and where it came from (real path).
    public var trashedPath: String?
    public var originalPath: String?
    /// Moves: allocated size measured by the helper before moving.
    public var bytes: Int64?
    /// `status` only.
    public var info: HelperStatusInfo?
    /// Non-fatal post-move persistence issue (item moved, but move record couldn't be written to disk).
    public var warning: String?

    public init(status: Status, message: String, trashedPath: String? = nil, originalPath: String? = nil,
                bytes: Int64? = nil, info: HelperStatusInfo? = nil, warning: String? = nil) {
        self.status = status
        self.message = message
        self.trashedPath = trashedPath
        self.originalPath = originalPath
        self.bytes = bytes
        self.info = info
        self.warning = warning
    }

    public static func ok(_ message: String) -> HelperReply { HelperReply(status: .ok, message: message) }
    public static func refused(_ message: String) -> HelperReply { HelperReply(status: .refused, message: message) }
    public static func failed(_ message: String) -> HelperReply { HelperReply(status: .failed, message: message) }

    public var succeeded: Bool { status == .ok }
}

/// Anything that can carry a request to the helper: the XPC client in the app, a stub in tests.
/// Synchronous on purpose (`TrashService` is synchronous and runs off the main thread), but always bounded: the XPC
/// client returns within the operation's deadline (`HelperDeadlines`) whatever the helper does.
public protocol PrivilegedHelping: Sendable {
    func perform(_ request: HelperRequest) -> HelperReply
    /// Whether the helper answers, matches this copy of Housekeeper and takes its requests. May be cached briefly.
    func health() -> HelperHealth
}

extension PrivilegedHelping {
    /// Asks for `status` through `perform` (stubs); the XPC client overrides this with a cached, bounded check.
    public func health() -> HelperHealth { HelperExpectation.current.evaluate(perform(HelperRequest(.status))) }
}

/// The JSON wire format: one request in, one reply out, through a single XPC method.
public enum HelperWire {
    public static func encode(_ request: HelperRequest) -> Data? { try? encoder.encode(request) }
    public static func encode(_ reply: HelperReply) -> Data {
        (try? encoder.encode(reply)) ?? Data(#"{"status":"failed","message":"The helper couldn't encode its reply."}"#.utf8)
    }

    public static func decodeRequest(_ data: Data) -> HelperRequest? {
        guard data.count <= maxMessageBytes else { return nil }
        return try? JSONDecoder().decode(HelperRequest.self, from: data)
    }

    public static func decodeReply(_ data: Data) -> HelperReply {
        guard data.count <= maxMessageBytes, let reply = try? JSONDecoder().decode(HelperReply.self, from: data) else {
            return .failed("The helper's reply couldn't be read.")
        }
        return reply
    }

    /// Paths are short; anything this large is not a real request.
    static let maxMessageBytes = 64 * 1024
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
}

/// The one XPC method. Requests and replies are `HelperRequest` / `HelperReply` as JSON.
@objc public protocol HelperXPCProtocol {
    func perform(_ request: Data, withReply reply: @escaping @Sendable (Data) -> Void)
}
