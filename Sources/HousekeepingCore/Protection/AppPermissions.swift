import Foundation

public enum TCCDatabase: String, Sendable, Codable { case user, system }

/// One allowed privacy grant, read from a TCC database.
public struct PermissionGrant: Identifiable, Sendable, Hashable {
    public var id: String { "\(database.rawValue)|\(service)|\(client)|\(indirectObject ?? "")" }
    /// Raw service name, e.g. `kTCCServiceAccessibility`.
    public let service: String
    /// Bundle ID, or an absolute path when `clientIsPath`.
    public let client: String
    public let clientIsPath: Bool
    /// 2 = allowed, 3 = limited.
    public let authValue: Int
    public let lastModified: Date?
    /// The controlled app for Automation grants.
    public let indirectObject: String?
    public let database: TCCDatabase

    public var info: TCCServiceInfo { TCCServiceInfo.of(service) }
    /// The name `tccutil` expects (without the `kTCCService` prefix).
    public var tccutilService: String {
        service.hasPrefix("kTCCService") ? String(service.dropFirst("kTCCService".count)) : service
    }
}

public struct TCCServiceInfo: Sendable, Hashable {
    public let name: String
    public let symbol: String
    /// System Settings anchor (`x-apple.systempreferences:com.apple.preference.security?<anchor>`).
    public let anchor: String
    /// Lower = more sensitive, listed first.
    public let rank: Int

    public static func of(_ service: String) -> TCCServiceInfo {
        let known: [String: (String, String, String, Int)] = [
            "kTCCServiceSystemPolicyAllFiles": ("Full Disk Access", "externaldrive.badge.checkmark", "Privacy_AllFiles", 0),
            "kTCCServiceAccessibility": ("Accessibility", "accessibility", "Privacy_Accessibility", 1),
            "kTCCServiceScreenCapture": ("Screen Recording", "rectangle.dashed.badge.record", "Privacy_ScreenCapture", 2),
            "kTCCServiceListenEvent": ("Input Monitoring", "keyboard", "Privacy_ListenEvent", 3),
            "kTCCServicePostEvent": ("Control keyboard & mouse", "cursorarrow.click", "Privacy_Accessibility", 4),
            "kTCCServiceEndpointSecurityClient": ("Endpoint Security", "shield.lefthalf.filled", "Privacy_AllFiles", 5),
            "kTCCServiceCamera": ("Camera", "camera", "Privacy_Camera", 6),
            "kTCCServiceMicrophone": ("Microphone", "mic", "Privacy_Microphone", 7),
            "kTCCServiceSystemPolicyAppBundles": ("App Management", "square.grid.2x2", "Privacy_AppBundles", 8),
            "kTCCServiceAppleEvents": ("Automation", "gearshape.2", "Privacy_Automation", 9),
            "kTCCServiceDeveloperTool": ("Developer Tools", "hammer", "Privacy_DevTools", 10),
            "kTCCServiceAddressBook": ("Contacts", "person.crop.circle", "Privacy_Contacts", 11),
            "kTCCServiceCalendar": ("Calendars", "calendar", "Privacy_Calendars", 12),
            "kTCCServiceReminders": ("Reminders", "checklist", "Privacy_Reminders", 13),
            "kTCCServicePhotos": ("Photos", "photo", "Privacy_Photos", 14),
            "kTCCServiceSystemPolicyDesktopFolder": ("Desktop folder", "menubar.dock.rectangle", "Privacy_FilesAndFolders", 15),
            "kTCCServiceSystemPolicyDocumentsFolder": ("Documents folder", "doc", "Privacy_FilesAndFolders", 15),
            "kTCCServiceSystemPolicyDownloadsFolder": ("Downloads folder", "arrow.down.circle", "Privacy_FilesAndFolders", 15),
            "kTCCServiceSystemPolicyRemovableVolumes": ("Removable volumes", "externaldrive", "Privacy_FilesAndFolders", 16),
            "kTCCServiceSystemPolicyNetworkVolumes": ("Network volumes", "network", "Privacy_FilesAndFolders", 16),
            "kTCCServiceSystemPolicyAppData": ("Other apps' data", "folder.badge.person.crop", "Privacy_AppData", 17),
            "kTCCServiceMediaLibrary": ("Media & Apple Music", "music.note", "Privacy_Media", 18),
            "kTCCServiceSpeechRecognition": ("Speech Recognition", "waveform", "Privacy_SpeechRecognition", 19),
            "kTCCServiceBluetoothAlways": ("Bluetooth", "dot.radiowaves.left.and.right", "Privacy_Bluetooth", 20),
            "kTCCServiceFocusStatus": ("Focus status", "moon", "Privacy_Focus", 21),
        ]
        if let (name, symbol, anchor, rank) = known[service] {
            return TCCServiceInfo(name: name, symbol: symbol, anchor: anchor, rank: rank)
        }
        let short = service.hasPrefix("kTCCService") ? String(service.dropFirst("kTCCService".count)) : service
        let spaced = short.reduce(into: "") { text, char in
            if char.isUppercase, let last = text.last, last.isLowercase { text.append(" ") }
            text.append(char)
        }
        return TCCServiceInfo(name: spaced, symbol: "lock.shield", anchor: "Privacy", rank: 50)
    }
}

/// All allowed grants of one app (or one command-line tool, by path).
public struct AppPermissions: Identifiable, Sendable, Hashable {
    public var id: String { client }
    public let client: String
    public let clientIsPath: Bool
    public let name: String
    public let grants: [PermissionGrant]
}

public enum TCCDatabaseState: Sendable, Equatable {
    case read(Int)
    case needsFullDiskAccess
    case missing
    case failed(String)
}

public struct PermissionsReport: Sendable {
    public var apps: [AppPermissions] = []
    public var user: TCCDatabaseState = .missing
    public var system: TCCDatabaseState = .missing
    public init() {}

    public var needsFullDiskAccess: Bool { user == .needsFullDiskAccess || system == .needsFullDiskAccess }
}

/// Reads the per-user and system TCC databases read-only (SQLite3 C API, immutable).
public enum TCCReader {
    static let query = """
        SELECT service, client, client_type, auth_value, last_modified, indirect_object_identifier \
        FROM access WHERE auth_value >= 2
        """

    public static func read(_ url: URL, database: TCCDatabase) -> Result<[PermissionGrant], SQLiteReadError> {
        SQLiteReader.query(url, query).map { rows in rows.compactMap { grant(from: $0, database: database) } }
    }

    static func grant(from row: SQLiteReader.Row, database: TCCDatabase) -> PermissionGrant? {
        guard row.count >= 6, let service = row[0].text, let client = row[1].text, !client.isEmpty,
              let auth = row[3].int else { return nil }
        let indirect = row[5].text.flatMap { $0 == "UNUSED" || $0.isEmpty ? nil : $0 }
        return PermissionGrant(service: service, client: client, clientIsPath: row[2].int == 1, authValue: Int(auth),
                               lastModified: row[4].int.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                               indirectObject: indirect, database: database)
    }

    public static func report(roots: Roots, apps: AppIndex) -> PermissionsReport {
        var report = PermissionsReport()
        var grants: [PermissionGrant] = []
        let sources: [(TCCDatabase, URL)] = [
            (.user, roots.home("Library/Application Support/com.apple.TCC/TCC.db")),
            (.system, roots.path("/Library/Application Support/com.apple.TCC/TCC.db")),
        ]
        for (database, url) in sources {
            let state: TCCDatabaseState
            switch read(url, database: database) {
            case .success(let found):
                grants += found
                state = .read(found.count)
            case .failure(.missing): state = .missing
            case .failure(.permissionDenied): state = .needsFullDiskAccess
            case .failure(.failed(let message)): state = .failed(message)
            }
            if database == .user { report.user = state } else { report.system = state }
        }
        report.apps = group(grants, apps: apps)
        return report
    }

    static func group(_ grants: [PermissionGrant], apps: AppIndex) -> [AppPermissions] {
        Dictionary(grouping: grants, by: \.client).map { client, grants in
            let isPath = grants.first?.clientIsPath ?? false
            let name = isPath ? (client as NSString).lastPathComponent
                : apps.app(bundleID: client)?.name ?? client
            let sorted = grants.sorted { ($0.info.rank, $0.info.name) < ($1.info.rank, $1.info.name) }
            return AppPermissions(client: client, clientIsPath: isPath, name: name, grants: sorted)
        }
        .sorted { lhs, rhs in
            let l = lhs.grants.first?.info.rank ?? 99, r = rhs.grants.first?.info.rank ?? 99
            return l != r ? l < r : lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Why a grant can't be revoked from Housekeeper (nil = it can).
    public static func revokeBlocker(_ grant: PermissionGrant, ownBundleID: String = AppIdentity.bundleID) -> String? {
        if grant.clientIsPath { return "Granted to a program by path; change it in System Settings." }
        if grant.client.caseInsensitiveCompare(ownBundleID) == .orderedSame { return "HouseKeeper needs this to scan." }
        return nil
    }

    /// `tccutil reset <service> <bundleID>`, run only on the user's click.
    public static func revokeStep(_ grant: PermissionGrant, ownBundleID: String = AppIdentity.bundleID) -> SystemStep? {
        guard revokeBlocker(grant, ownBundleID: ownBundleID) == nil else { return nil }
        return .user(SystemCommand("/usr/bin/tccutil", ["reset", grant.tccutilService, grant.client]))
    }
}
