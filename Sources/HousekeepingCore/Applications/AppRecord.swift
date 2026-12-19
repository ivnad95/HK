import Foundation

/// How an app's code signature looks. Read with the Security framework; never modified.
public struct SigningInfo: Sendable, Hashable {
    public enum Status: String, Sendable, Hashable {
        /// Signed by Apple itself (Apple certificate chain, no Team ID).
        case apple
        /// Signed with a developer certificate (Developer ID, or re-signed by the App Store).
        case developer
        /// Signed without an identity: anyone can produce this signature.
        case adHoc
        case unsigned
        /// The signature couldn't be read (for example a damaged bundle).
        case unreadable
    }

    public let status: Status
    public let teamID: String?
    /// Organisation from the signing certificate, e.g. "Example Ltd".
    public let vendorName: String?
    /// App groups from the signature's entitlements (`group.<id>`, `<TeamID>.<name>`): the names of the app's
    /// group containers. Empty for unsigned apps.
    public let applicationGroups: [String]

    public init(status: Status, teamID: String? = nil, vendorName: String? = nil, applicationGroups: [String] = []) {
        self.status = status
        self.teamID = teamID
        self.vendorName = vendorName
        self.applicationGroups = applicationGroups
    }

    /// SPEC §2.5: "suspicious" = unsigned or ad-hoc signed.
    public var isSuspicious: Bool { status == .unsigned || status == .adHoc }
}

/// One installed app in `/Applications` or `~/Applications`.
public struct AppRecord: Identifiable, Sendable, Hashable {
    public var id: String { url.path }
    public let url: URL
    /// The Applications folder it was found in; the path guard keeps the uninstall inside it.
    public let allowedRoot: URL
    public let name: String
    public let bundleID: String?
    /// `CFBundleShortVersionString` (what people see).
    public let version: String?
    /// `CFBundleVersion` (what Sparkle compares).
    public let build: String?
    public let bundleName: String?
    public let executableName: String?
    /// Sparkle `SUFeedURL`, if the app declares one.
    public let sparkleFeed: URL?
    /// `Contents/_MASReceipt/receipt` is present.
    public let isAppStore: Bool
    public let copyright: String?
    public var signing: SigningInfo
    public var allocatedSize: Int64
    public var lastUsed: Date?
    public var dateAdded: Date?
    /// Why this app can never be removed (part of macOS, Housekeeper itself), or nil.
    public let lockReason: String?
    /// The current user can't write to the bundle or its folder, so moving it will likely fail.
    /// Housekeeper doesn't ask for administrator rights; it reports the failure instead.
    public let needsOwnerRights: Bool
    /// `CFBundleName`, which can be shorter than the display name ("Chrome" for "Google Chrome").
    public let shortName: String?
    /// Bundle IDs of the helpers, XPC services, plug-ins, frameworks, login items and extensions inside the bundle.
    public let componentIdentifiers: [String]
    /// `SMPrivilegedExecutables` labels: the names of the app's privileged helpers and their launchd jobs.
    public let helperLabels: [String]

    public init(url: URL, allowedRoot: URL, name: String, bundleID: String?, version: String? = nil,
                build: String? = nil, bundleName: String? = nil, executableName: String? = nil,
                sparkleFeed: URL? = nil, isAppStore: Bool = false, copyright: String? = nil,
                signing: SigningInfo = SigningInfo(status: .unreadable), allocatedSize: Int64 = 0,
                lastUsed: Date? = nil, dateAdded: Date? = nil, lockReason: String? = nil,
                needsOwnerRights: Bool = false, shortName: String? = nil, componentIdentifiers: [String] = [],
                helperLabels: [String] = []) {
        self.shortName = shortName
        self.componentIdentifiers = componentIdentifiers
        self.helperLabels = helperLabels
        storedIdentifiers = Self.identifiers(bundleID: bundleID, componentIdentifiers: componentIdentifiers,
                                             helperLabels: helperLabels)
        self.url = url
        self.allowedRoot = allowedRoot
        self.name = name
        self.bundleID = bundleID
        self.version = version
        self.build = build
        self.bundleName = bundleName
        self.executableName = executableName
        self.sparkleFeed = sparkleFeed
        self.isAppStore = isAppStore
        self.copyright = copyright
        self.signing = signing
        self.allocatedSize = allocatedSize
        self.lastUsed = lastUsed
        self.dateAdded = dateAdded
        self.lockReason = lockReason
        self.needsOwnerRights = needsOwnerRights
    }

    public var canUninstall: Bool { lockReason == nil }

    /// Last opened, or (never opened) when it was added. Nil when neither is known.
    public var lastActivity: Date? { lastUsed ?? dateAdded }

    /// SPEC §2.5 "unused": not opened for more than 90 days (or never, and added that long ago).
    public func isUnused(now: Date = Date(), days: Int = 90) -> Bool {
        guard let activity = lastActivity else { return false }
        return now.timeIntervalSince(activity) > Double(days) * 86_400
    }

    /// Names folders may be called after: display name, bundle name, short name, file name, executable.
    public var matchNames: [String] {
        var seen = Set<String>()
        let candidates = [name, bundleName, shortName, url.deletingPathExtension().lastPathComponent, executableName]
        return candidates.compactMap { $0 }.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Everything Library items may be named after by ID: the bundle ID (with and without a Team ID in front of
    /// it), then the helpers' IDs and labels. Computed once: the finder tests it against every Library entry.
    public var identifiers: [String] { storedIdentifiers }
    private let storedIdentifiers: [String]

    static func identifiers(bundleID: String?, componentIdentifiers: [String], helperLabels: [String]) -> [String] {
        var seen = Set<String>()
        let own = [bundleID, bundleID.flatMap(ComponentMatcher.strippingTeamIDPrefix)].compactMap { $0 }
        return (own + componentIdentifiers + helperLabels).filter { seen.insert($0.lowercased()).inserted }
    }

    /// Vendor shown in the facet list.
    public var vendorDisplayName: String {
        switch signing.status {
        case .apple: return "Apple"
        case .unsigned: return "Unsigned"
        case .adHoc: return "Ad-hoc signed"
        case .unreadable: return "Unknown signature"
        case .developer:
            return signing.vendorName ?? copyright.flatMap(CodeSigning.vendor(fromCopyright:))
                ?? signing.teamID.map { "Team \($0)" } ?? "Unknown developer"
        }
    }

    /// Facet key: the vendor's name when signed by a developer (one developer can use several
    /// Team IDs), otherwise the signing status.
    public var vendorKey: String {
        if signing.status == .developer { return "vendor:\(vendorDisplayName.lowercased())" }
        return "status:\(signing.status.rawValue)"
    }
}

/// Component groups shown when an app is expanded (SPEC §2.5), in display order.
public enum ComponentKind: String, CaseIterable, Sendable, Hashable {
    case binaries, dockIcon, logs, preferences, supportingFiles, caches, containers, savedState, launchAgents, receipts

    public var title: String {
        switch self {
        case .binaries: "Binaries"
        case .dockIcon: "Dock Icon"
        case .logs: "Logs"
        case .preferences: "Preferences"
        case .supportingFiles: "Supporting Files"
        case .caches: "Caches"
        case .containers: "Containers"
        case .savedState: "Saved State"
        case .launchAgents: "Launch Agents"
        case .receipts: "Package Receipts"
        }
    }

    public var symbol: String {
        switch self {
        case .binaries: "cube"
        case .dockIcon: "dock.rectangle"
        case .logs: "doc.text"
        case .preferences: "slider.horizontal.3"
        case .supportingFiles: "folder"
        case .caches: "archivebox"
        case .containers: "shippingbox"
        case .savedState: "macwindow.on.rectangle"
        case .launchAgents: "bolt.horizontal.circle"
        case .receipts: "doc.plaintext"
        }
    }
}

/// How a component was tied to its app. Name matches are less certain, so never preselected.
public enum ComponentMatch: String, Sendable, Hashable {
    case bundle, bundleID, name, program, receipt, dock
}

/// One thing that belongs to an app: a file or folder, a Dock tile or a package receipt.
public struct AppComponent: Identifiable, Sendable, Hashable {
    public var id: String
    public let kind: ComponentKind
    /// Nil for the Dock tile and package receipts, which aren't files Housekeeper moves.
    public let url: URL?
    /// The Library folder the item was found in; the path guard keeps the move inside it.
    public let allowedRoot: URL?
    public let title: String
    public var detail: String?
    public var allocatedSize: Int64
    public let match: ComponentMatch
    /// False for informational rows and root-owned items (no privileged helper in v1).
    public let canTrash: Bool
    public let risk: Risk
    /// Installer package ID for `.receipts` rows.
    public let packageID: String?
    /// False until the size has been measured (discovery is fast; measuring can take longer).
    public var isMeasured = true
    /// Bytes that may stay on disk after the Trash is emptied (APFS clones, other hard links). An upper bound.
    public var sharedSize: Int64 = 0

    public init(kind: ComponentKind, url: URL?, allowedRoot: URL?, title: String, detail: String? = nil,
                allocatedSize: Int64 = 0, match: ComponentMatch, canTrash: Bool, risk: Risk, packageID: String? = nil) {
        id = url?.path ?? packageID.map { "receipt:\($0)" } ?? "\(kind.rawValue):\(title)"
        self.kind = kind
        self.url = url
        self.allowedRoot = allowedRoot
        self.title = title
        self.detail = detail
        self.allocatedSize = allocatedSize
        self.match = match
        self.canTrash = canTrash
        self.risk = risk
        self.packageID = packageID
    }

    /// Preselected when the app is selected: certain matches that can be moved.
    public var isRecommended: Bool { canTrash && risk == .safe }
}
