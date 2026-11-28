import Foundation
import Testing
@testable import HousekeepingCore

/// The product is called Housekeeper; a few internal identifiers keep the name "Housekeeping" because settings,
/// privacy permissions, the Undo ledger and the helper's trust are tied to them. Read-only checks of the repo files.
@Suite("Naming")
struct NamingTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    static func plist(_ relative: String) throws -> [String: Any] {
        let data = try Data(contentsOf: repo.appendingPathComponent(relative))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test func theAppIsCalledHousekeeper() throws {
        let info = try Self.plist("Resources/Info.plist")
        #expect(info["CFBundleName"] as? String == "Housekeeper")
        #expect(info["CFBundleDisplayName"] as? String == "Housekeeper")
        #expect(info["CFBundleExecutable"] as? String == "Housekeeper")
        let bundle = try String(contentsOf: Self.repo.appendingPathComponent("scripts/lib/bundle-app.zsh"), encoding: .utf8)
        #expect(bundle.contains("APP=build/Housekeeper.app"))
        #expect(bundle.contains("EXECUTABLE=Housekeeper"))
        #expect(bundle.contains("bundle_id=app.housekeeping.mac name=Housekeeper"))
    }

    @Test func internalIdentifiersKeepTheirNames() throws {
        let info = try Self.plist("Resources/Info.plist")
        #expect(info["CFBundleIdentifier"] as? String == "app.housekeeping.mac")
        #expect(AppIdentity.defaultBundleID == "app.housekeeping.mac")
        #expect(HelperConstants.machServiceName == "app.housekeeping.helper")
        #expect(HelperConstants.plistName == "app.housekeeping.helper.plist")
        #expect(HelperConstants.bundleProgram == "Contents/MacOS/HousekeepingHelper")
        #expect(Roots.system.appData.path.hasSuffix("/Library/Application Support/Housekeeping"))
    }

    /// AppKit registers `NSApp.servicesProvider` under the app's name, so Finder's Services must ask for that port.
    @Test func servicesUseTheAppsName() throws {
        let info = try Self.plist("Resources/Info.plist")
        #expect(FinderService.portName == info["CFBundleExecutable"] as? String)
        #expect(FinderService.portName == info["CFBundleName"] as? String)
        let services = try #require(try Self.plist("Resources/Info.d/20-services.plist")["NSServices"] as? [[String: Any]])
        #expect(services.allSatisfy { $0["NSPortName"] as? String == "Housekeeper" })
    }
}
