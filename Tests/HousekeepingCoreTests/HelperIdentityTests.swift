import Foundation
import Testing
@testable import HousekeepingCore

/// One identity rule for the helper's launchd names, used by the app, the helper and the bundle hook.
@Suite("HelperIdentity")
struct HelperIdentityTests {
    @Test func namesComeFromTheAppsBundleID() throws {
        let production = try #require(HelperIdentity(appBundleID: "app.housekeeping.mac"))
        #expect(production.label == "app.housekeeping.helper" && production.machServiceName == "app.housekeeping.helper")
        #expect(production.plistName == "app.housekeeping.helper.plist")
        #expect(production == .production)
        #expect(production.label == HelperConstants.machServiceName && production.plistName == HelperConstants.plistName)

        let dev = try #require(HelperIdentity(appBundleID: "app.housekeeping.mac.dev"))
        #expect(dev.label == "app.housekeeping.helper.dev" && dev.plistName == "app.housekeeping.helper.dev.plist")
        #expect(dev.appBundleID == "app.housekeeping.mac.dev")
        #expect(dev.helperCodeIdentifier == HelperConstants.helperIdentifier)
        #expect(HelperIdentity(appBundleID: "app.housekeeping.mac.beta-2.x")?.label == "app.housekeeping.helper.beta-2.x")
    }

    @Test(arguments: ["", "com.example.app", "app.housekeeping.macx", "app.housekeeping.mac.", "app.housekeeping.mac..dev",
                      "app.housekeeping.mac.de v", "app.housekeeping.mac.dev\"", "app.housekeeping.mac.dév",
                      "app.housekeeping.helper", "xapp.housekeeping.mac"])
    func otherBundleIDsHaveNoHelper(_ id: String) {
        #expect(HelperIdentity(appBundleID: id) == nil)
    }

    @Test func testsAndSwiftRunUseTheProductionNames() {
        #expect(HelperIdentity.current == .production)
    }

    @Test func theHelperFindsItsNamesInTheAppItRunsFrom() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let dev = try fx.appBundle("/Applications/Housekeeper Dev.app", bundleID: "app.housekeeping.mac.dev", build: "97")
        #expect(HelperIdentity.of(appBundle: dev)?.label == "app.housekeeping.helper.dev")
        #expect(HelperAppInfo.read(dev) == HelperAppInfo(bundleID: "app.housekeeping.mac.dev", build: "97"))
        let other = try fx.appBundle("/Applications/Other.app", bundleID: "com.example.other")
        #expect(HelperIdentity.of(appBundle: other) == nil)
        #expect(HelperIdentity.of(appBundle: fx.resolve("/Applications/Missing.app")) == nil)
    }

    @Test func bundleLayoutFollowsTheFlavour() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let dev = try #require(HelperIdentity(appBundleID: "app.housekeeping.mac.dev"))
        let app = try fx.dir("/Applications/Housekeeper Dev.app")
        let helper = try fx.file("/Applications/Housekeeper Dev.app/Contents/MacOS/HousekeepingHelper")
        chmod(helper.path, 0o755)
        let plist: [String: Any] = ["Label": dev.label, "BundleProgram": HelperConstants.bundleProgram,
                                    "MachServices": [dev.machServiceName: true], "AssociatedBundleIdentifiers": [dev.appBundleID]]
        _ = try fx.plist("/Applications/Housekeeper Dev.app/Contents/Library/LaunchDaemons/\(dev.plistName)", plist)
        #expect(HelperBundleLayout.problems(in: app, identity: dev) == [])
        // The production names don't fit a dev bundle, and the other way round.
        #expect(!HelperBundleLayout.problems(in: app, identity: .production).isEmpty)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        #expect(HelperBundleLayout.plistProblems(data, identity: .production).count == 3) // label, service, bundle ID
    }

    /// The bundle hook's plist writer, run for real (sourced without $APP, so nothing is built or signed). It writes only
    /// into this fixture.
    @Test(arguments: ["app.housekeeping.mac", "app.housekeeping.mac.dev"])
    func theBundleHookWritesThePlistForTheBundleItPackages(_ bundleID: String) throws {
        let fx = try Fixture(); defer { fx.remove() }
        let identity = try #require(HelperIdentity(appBundleID: bundleID))
        let out = fx.resolve("/out.plist")
        let result = try Self.hook(["housekeeping_helper_plist", bundleID, out.path])
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.trimmingCharacters(in: .whitespacesAndNewlines) == identity.label)
        let data = try Data(contentsOf: out)
        #expect(HelperBundleLayout.plistProblems(data, identity: identity) == [])
        if identity == .production {
            // Same as the reference plist in Resources/LaunchDaemons.
            let reference = try Data(contentsOf: HelperBundleTests.repo
                .appendingPathComponent("Resources/LaunchDaemons/\(HelperConstants.plistName)"))
            let written = try PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary
            let expected = try PropertyListSerialization.propertyList(from: reference, format: nil) as? NSDictionary
            #expect(written == expected)
        }
    }

    @Test func theBundleHookRefusesOtherBundleIDs() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let out = fx.resolve("/out.plist")
        let result = try Self.hook(["housekeeping_helper_plist", "com.example.other", out.path])
        #expect(result.status != 0)
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }

    /// `zsh -c 'set -euo pipefail; source scripts/bundle.d/10-helper.sh; <args>'` with APP unset.
    static func hook(_ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.currentDirectoryURL = HelperBundleTests.repo
        process.arguments = ["-c", "set -euo pipefail; source scripts/bundle.d/10-helper.sh; \"$@\"", "hook"] + arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }
}
