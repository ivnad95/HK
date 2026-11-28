import Foundation
import Security
import Testing
@testable import HousekeepingCore

/// The launchd plist, the bundle layout, the bundle hook, the helper's signing identity and the code requirements.
/// Read-only: nothing is registered, loaded or run.
@Suite("HelperBundle")
struct HelperBundleTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    static let builtApp = repo.appendingPathComponent("build/Housekeeper.app")

    @Test func theShippedPlistIsOnDemandAndStartsFromTheBundle() throws {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/LaunchDaemons/\(HelperConstants.plistName)"))
        #expect(HelperBundleLayout.plistProblems(data) == [])
    }

    @Test func plistMistakesAreCaught() throws {
        let wrong: [String: Any] = ["Label": "other", "ProgramArguments": ["/tmp/x"], "RunAtLoad": true, "KeepAlive": true,
                                    "MachServices": ["other": true]]
        let data = try PropertyListSerialization.data(fromPropertyList: wrong, format: .xml, options: 0)
        #expect(HelperBundleLayout.plistProblems(data).count == 7)
        #expect(HelperBundleLayout.plistProblems(Data("nope".utf8)).count == 1)
    }

    @Test func bundleLayoutIsChecked() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = try fx.dir("/Applications/Housekeeper.app")
        #expect(HelperBundleLayout.problems(in: app).count == 2)
        let helper = try fx.file("/Applications/Housekeeper.app/Contents/MacOS/HousekeepingHelper")
        chmod(helper.path, 0o755)
        let shipped = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/LaunchDaemons/\(HelperConstants.plistName)"))
        try fx.file("/Applications/Housekeeper.app/Contents/Library/LaunchDaemons/\(HelperConstants.plistName)", contents: shipped)
        #expect(HelperBundleLayout.problems(in: app) == [])
        #expect(HelperBundleLayout.plist(in: app).path.hasSuffix("Contents/Library/LaunchDaemons/app.housekeeping.helper.plist"))
    }

    @Test func theBundleHookSignsTheHelperBeforeTheApp() throws {
        let hook = try String(contentsOf: Self.repo.appendingPathComponent("scripts/bundle.d/10-helper.sh"), encoding: .utf8)
        #expect(hook.contains("Contents/MacOS/HousekeepingHelper"))
        #expect(hook.contains("Contents/Library/LaunchDaemons"))
        #expect(hook.contains("codesign --force --sign -"))
        for forbidden in ["launchctl", "sudo", "SMAppService.daemon", "register"] where hook.contains(forbidden) {
            // Mentioned only in comments.
            let code = hook.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
            #expect(!code.contains { $0.contains(forbidden) }, "\(forbidden)")
        }
        let bundle = try String(contentsOf: Self.repo.appendingPathComponent("scripts/lib/bundle-app.zsh"), encoding: .utf8)
        let hooks = try #require(bundle.range(of: "source \"$hook\""))
        let appSigning = try #require(bundle.range(of: "codesign --force --sign - --timestamp=none \"$APP\""))
        #expect(hooks.lowerBound < appSigning.lowerBound)
    }

    @Test func theHelperCarriesItsIdentifier() throws {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("Sources/HousekeepingHelper/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["CFBundleIdentifier"] as? String == HelperConstants.helperIdentifier)
        #expect(HelperConstants.machServiceName == HelperConstants.helperIdentifier)
    }

    @Test func requirementStrings() {
        let developerID = SigningIdentity(identifier: "x", teamID: "AB12CD34EF", cdhash: nil, isAdHoc: false)
        let adHoc = SigningIdentity(identifier: "x", teamID: nil, cdhash: Data(repeating: 0xAB, count: 20), isAdHoc: true)
        let teamRequirement = HelperCodeRequirement.requirement(identifier: "app.housekeeping.mac", for: developerID)
        #expect(teamRequirement == #"anchor apple generic and identifier "app.housekeeping.mac" and certificate leaf[subject.OU] = "AB12CD34EF""#)
        let hashRequirement = HelperCodeRequirement.requirement(identifier: "app.housekeeping.mac", for: adHoc)
        #expect(hashRequirement == "identifier \"app.housekeeping.mac\" and cdhash H\"\(String(repeating: "ab", count: 20))\"")
        #expect(HelperCodeRequirement.isValid(teamRequirement!) && HelperCodeRequirement.isValid(hashRequirement!))
        // Nothing to pin, or something that would need quoting: no requirement (the helper then refuses everyone).
        #expect(HelperCodeRequirement.requirement(identifier: "x", for: SigningIdentity(identifier: "x", teamID: nil, cdhash: nil, isAdHoc: true)) == nil)
        #expect(HelperCodeRequirement.requirement(identifier: "a\" or true", for: adHoc) == nil)
        let oddTeam = SigningIdentity(identifier: "x", teamID: "bad\"team", cdhash: nil, isAdHoc: false)
        #expect(HelperCodeRequirement.requirement(identifier: "x", for: oddTeam) == nil)
    }

    @Test func enclosingAppIsFoundFromTheHelperPath() {
        let app = HelperCodeRequirement.enclosingApp(of: URL(fileURLWithPath: "/nonexistent/Housekeeper.app/Contents/MacOS/HousekeepingHelper"))
        #expect(app?.path == "/nonexistent/Housekeeper.app")
        #expect(HelperCodeRequirement.enclosingApp(of: URL(fileURLWithPath: "/usr/local/bin/HousekeepingHelper")) == nil)
    }

    @Test func wireFormatIsClosed() throws {
        let request = HelperRequest(.moveToTrash(path: "/Library/Caches/x", allowedRoot: "/Library/Caches"))
        #expect(HelperWire.decodeRequest(try #require(HelperWire.encode(request))) == request)
        #expect(HelperWire.decodeRequest(Data(#"{"version":1,"operation":{"truncate":{"path":"/x"}}}"#.utf8)) == nil)
        #expect(HelperWire.decodeReply(Data("{".utf8)).status == .failed)
    }

    /// After `scripts/bundle.sh`: the built bundle has both files, and its signatures meet the requirements each side
    /// computes (checked statically; the helper is never started).
    @Test(.enabled(if: FileManager.default.fileExists(atPath: builtApp.appendingPathComponent(HelperConstants.bundleProgram).path)))
    func theBuiltBundleMeetsItsOwnRequirements() throws {
        // M14: the helper derives its names from the bundle it runs from; the hook wrote the plist for that bundle ID.
        let identity = try #require(HelperIdentity.of(appBundle: Self.builtApp))
        #expect(HelperBundleLayout.problems(in: Self.builtApp, identity: identity) == [])
        #expect(HelperCodeRequirement.enclosingApp(of: HelperBundleLayout.helperBinary(in: Self.builtApp))?.lastPathComponent
                == Self.builtApp.lastPathComponent)
        let helperRequirement = try #require(HelperCodeRequirement.helperRequirement(appBundle: Self.builtApp))
        let appIdentity = try #require(HelperCodeRequirement.identity(ofCodeAt: Self.builtApp, validate: true))
        #expect(appIdentity.identifier == HelperConstants.appIdentifier)
        let appRequirement = try #require(HelperCodeRequirement.requirement(identifier: HelperConstants.appIdentifier, for: appIdentity))
        #expect(Self.satisfies(Self.builtApp, appRequirement))
        #expect(Self.satisfies(HelperBundleLayout.helperBinary(in: Self.builtApp), helperRequirement))
        #expect(!Self.satisfies(Self.builtApp, helperRequirement))
    }

    static func satisfies(_ url: URL, _ requirement: String) -> Bool {
        var code: SecStaticCode?
        var compiled: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, [], compiled) == errSecSuccess
    }
}
