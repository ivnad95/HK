import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Protection · app permissions")
struct ProtectionPermissionsTests {
    /// The columns of macOS's `access` table that Housekeeper reads, plus a few it ignores.
    static let schema = """
        CREATE TABLE access (service TEXT NOT NULL, client TEXT NOT NULL, client_type INTEGER NOT NULL, \
        auth_value INTEGER NOT NULL, auth_reason INTEGER NOT NULL, auth_version INTEGER NOT NULL, csreq BLOB, \
        policy_id INTEGER, indirect_object_identifier_type INTEGER, \
        indirect_object_identifier TEXT NOT NULL DEFAULT 'UNUSED', indirect_object_code_identity BLOB, flags INTEGER, \
        last_modified INTEGER NOT NULL DEFAULT 0, \
        PRIMARY KEY (service, client, client_type, indirect_object_identifier))
        """

    static func row(_ service: String, _ client: String, type: Int = 0, auth: Int = 2, indirect: String = "UNUSED") -> String {
        "INSERT INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, last_modified) "
            + "VALUES ('\(service)', '\(client)', \(type), \(auth), 4, 1, '\(indirect)', 1800000000)"
    }

    static func makeDatabases(_ fx: Fixture) throws {
        try FixtureDB.create(fx.resolve("/Library/Application Support/com.apple.TCC/TCC.db"), [schema,
            row("kTCCServiceSystemPolicyAllFiles", "com.tunebox.player"),
            row("kTCCServiceAccessibility", "com.tunebox.player"),
            row("kTCCServiceScreenCapture", "com.inkwell.editor"),
            row("kTCCServiceScreenCapture", "com.denied.app", auth: 0),
            row("kTCCServiceAccessibility", "/usr/local/bin/helper", type: 1),
            row("kTCCServiceSystemPolicyAllFiles", "app.housekeeping.mac"),
        ])
        try FixtureDB.create(fx.resolve("~/Library/Application Support/com.apple.TCC/TCC.db"), [schema,
            row("kTCCServiceMicrophone", "com.inkwell.editor", auth: 3),
            row("kTCCServiceAppleEvents", "com.inkwell.editor", indirect: "com.apple.finder"),
            row("kTCCServiceCamera", "com.unknown.app", auth: 1),
        ])
    }

    @Test func readsAllowedGrantsFromBothDatabases() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.makeDatabases(fx)
        let apps = AppIndex(apps: [InstalledApp(name: "Tunebox", bundleID: "com.tunebox.player", url: fx.resolve("/Applications/Tunebox.app")),
                                   InstalledApp(name: "Inkwell", bundleID: "com.inkwell.editor", url: fx.resolve("/Applications/Inkwell.app"))])
        let report = TCCReader.report(roots: fx.roots, apps: apps)
        #expect(report.system == .read(5) && report.user == .read(2) && !report.needsFullDiskAccess)

        let byClient = Dictionary(uniqueKeysWithValues: report.apps.map { ($0.client, $0) })
        #expect(Set(byClient.keys) == ["com.tunebox.player", "com.inkwell.editor", "/usr/local/bin/helper", "app.housekeeping.mac"])
        let tunebox = try #require(byClient["com.tunebox.player"])
        #expect(tunebox.name == "Tunebox")
        #expect(tunebox.grants.map(\.info.name) == ["Full Disk Access", "Accessibility"]) // most sensitive first
        let inkwell = try #require(byClient["com.inkwell.editor"])
        #expect(inkwell.grants.map(\.info.name) == ["Screen Recording", "Microphone", "Automation"])
        #expect(inkwell.grants.first { $0.service == "kTCCServiceAppleEvents" }?.indirectObject == "com.apple.finder")
        #expect(inkwell.grants.first { $0.service == "kTCCServiceMicrophone" }?.authValue == 3)
        let tool = try #require(byClient["/usr/local/bin/helper"])
        #expect(tool.clientIsPath && tool.name == "helper")
        #expect(tunebox.grants.first?.lastModified == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func lockedDatabaseMeansFullDiskAccess() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.makeDatabases(fx)
        fx.lock(fx.resolve("/Library/Application Support/com.apple.TCC/TCC.db"))
        let report = TCCReader.report(roots: fx.roots, apps: AppIndex(apps: []))
        #expect(report.system == .needsFullDiskAccess && report.needsFullDiskAccess)
        #expect(report.user == .read(2))
    }

    @Test func missingAndForeignDatabases() throws {
        let fx = try Fixture(); defer { fx.remove() }
        #expect(TCCReader.report(roots: fx.roots, apps: AppIndex(apps: [])).system == .missing)
        try FixtureDB.create(fx.resolve("/Library/Application Support/com.apple.TCC/TCC.db"), ["CREATE TABLE other(x)"])
        guard case .failed = TCCReader.report(roots: fx.roots, apps: AppIndex(apps: [])).system else {
            Issue.record("expected a failed state for an unknown schema"); return
        }
    }

    @Test func readingNeverWritesSideFiles() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.makeDatabases(fx)
        let folder = fx.resolve("/Library/Application Support/com.apple.TCC")
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        let modified = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("TCC.db").path)[.modificationDate] as? Date
        _ = TCCReader.report(roots: fx.roots, apps: AppIndex(apps: []))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == before)
        #expect(try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("TCC.db").path)[.modificationDate] as? Date == modified)
    }

    @Test func revokeUsesTccutilWithExactArguments() async throws {
        let grant = PermissionGrant(service: "kTCCServiceScreenCapture", client: "com.inkwell.editor", clientIsPath: false,
                                    authValue: 2, lastModified: nil, indirectObject: nil, database: .system)
        let step = try #require(TCCReader.revokeStep(grant, ownBundleID: "app.housekeeping.mac"))
        let runner = RecordingCommandRunner()
        let outcome = await SystemChanger(runner: runner, simulate: false).perform(step, confirmed: UserConfirmation())
        #expect(outcome.isSuccess)
        #expect(runner.calls == [["/usr/bin/tccutil", "reset", "ScreenCapture", "com.inkwell.editor"]])
    }

    @Test func pathClientsAndHousekeeperItselfCantBeRevoked() {
        let path = PermissionGrant(service: "kTCCServiceAccessibility", client: "/usr/local/bin/helper", clientIsPath: true,
                                   authValue: 2, lastModified: nil, indirectObject: nil, database: .system)
        let own = PermissionGrant(service: "kTCCServiceSystemPolicyAllFiles", client: "app.housekeeping.mac", clientIsPath: false,
                                  authValue: 2, lastModified: nil, indirectObject: nil, database: .system)
        #expect(TCCReader.revokeStep(path, ownBundleID: "app.housekeeping.mac") == nil)
        #expect(TCCReader.revokeStep(own, ownBundleID: "app.housekeeping.mac") == nil)
        #expect(TCCReader.revokeBlocker(own, ownBundleID: "app.housekeeping.mac") != nil)
    }

    @Test func serviceNames() {
        #expect(TCCServiceInfo.of("kTCCServiceSystemPolicyAllFiles").name == "Full Disk Access")
        #expect(TCCServiceInfo.of("kTCCServiceSomethingNew").name == "Something New")
        #expect(PermissionGrant(service: "kTCCServiceListenEvent", client: "x", clientIsPath: false, authValue: 2,
                                lastModified: nil, indirectObject: nil, database: .user).tccutilService == "ListenEvent")
    }
}
