import Darwin
import Foundation

/// What the helper says about itself in reply to `status`.
public struct HelperStatusInfo: Codable, Sendable, Equatable {
    public let protocolVersion: Int
    /// `CFBundleVersion` of the app bundle the helper runs from (nil outside a bundle, e.g. in tests).
    public let build: String?
    /// That app bundle. launchd starts the helper from the bundle that registered it, so this tells which copy it is.
    public let appPath: String?
    /// False when the connection may only ask for status (the requester isn't the user at the console).
    public let accepted: Bool
    /// The requester as the helper sees it (nil when it couldn't be identified).
    public let uid: UInt32?
    /// Why `accepted` is false.
    public let note: String?

    public init(protocolVersion: Int, build: String?, appPath: String?, accepted: Bool, uid: UInt32?, note: String? = nil) {
        self.protocolVersion = protocolVersion
        self.build = build
        self.appPath = appPath
        self.accepted = accepted
        self.uid = uid
        self.note = note
    }
}

/// The three states Settings shows for an installed helper. Anything but `connected` means nothing is sent to it.
public enum HelperHealth: Sendable, Equatable {
    /// It answered, speaks this protocol, comes from this build and takes this account's requests.
    case connected(HelperStatusInfo)
    /// No usable answer in time: launchd couldn't start it, it stopped, closed the connection, or refused this account.
    case notResponding(String)
    /// It answered, but it isn't the helper this copy of Housekeeper needs (older protocol, other build, other copy).
    case needsReinstall(String)

    public var isConnected: Bool { if case .connected = self { true } else { false } }

    public var message: String {
        switch self {
        case .connected: "HouseKeeper's helper is connected."
        case .notResponding(let reason), .needsReinstall(let reason): reason
        }
    }
}

/// What this copy of Housekeeper expects from its helper.
public struct HelperExpectation: Sendable, Equatable {
    public var protocolVersion: Int
    /// This app's `CFBundleVersion`; nil = don't compare builds (`swift run`, tests).
    public var build: String?
    public var uid: UInt32

    public init(protocolVersion: Int = HelperConstants.protocolVersion, build: String? = nil, uid: UInt32 = getuid()) {
        self.protocolVersion = protocolVersion
        self.build = build
        self.uid = uid
    }

    /// From the running app bundle (no build check outside one).
    public static var current: HelperExpectation {
        HelperExpectation(build: AppIdentity.bundleURL.flatMap { HelperAppInfo.read($0)?.build })
    }

    /// Classifies a reply to `status`. Transport failures (timeouts, closed connections) never get here; the client
    /// reports them as `notResponding`.
    public func evaluate(_ reply: HelperReply) -> HelperHealth {
        guard reply.succeeded, let info = reply.info else {
            return .needsReinstall("The installed helper is from an older HouseKeeper: it doesn't answer status checks.")
        }
        let copy = info.appPath.map { " It runs from \($0)." } ?? ""
        guard info.protocolVersion == protocolVersion else {
            return .needsReinstall("The installed helper speaks version \(info.protocolVersion); this copy of HouseKeeper needs version \(protocolVersion).\(copy)")
        }
        if let build, let theirs = info.build, theirs != build {
            return .needsReinstall("The installed helper comes from build \(theirs) of HouseKeeper; this copy is build \(build).\(copy)")
        }
        guard info.accepted else {
            return .notResponding(info.note ?? "The helper answered, but doesn't take requests from this account.")
        }
        if let uid = info.uid, uid != self.uid {
            return .notResponding("The helper answered for a different account.")
        }
        return .connected(info)
    }
}

/// How long the app waits for the helper. Every call is bounded by one of these; nothing waits indefinitely.
public struct HelperDeadlines: Sendable, Equatable {
    /// A status check, which is also the first message on a fresh connection (launchd starts the helper for it).
    public var connect: Double
    /// Moving an item to the Trash or putting it back (the helper measures it first).
    public var move: Double
    /// Admin commands (DNS, Spotlight, receipts, snapshots, Wi-Fi, `launchctl bootout`).
    public var admin: Double
    /// How long a status answer is reused before the next request checks again.
    public var statusCache: Double

    public init(connect: Double = 5, move: Double = 60, admin: Double = 120, statusCache: Double = 10) {
        self.connect = connect
        self.move = move
        self.admin = admin
        self.statusCache = statusCache
    }

    public static let standard = HelperDeadlines()

    public func seconds(for operation: HelperOperation) -> Double {
        switch operation {
        case .status: connect
        case .moveToTrash, .restore: move
        case .flushDNS, .purgeMemory, .reindexSpotlight, .bootoutAndTrashLaunchDaemon, .forgetPackageReceipt, .thinLocalSnapshots,
             .removeWiFiNetwork: admin
        }
    }
}
