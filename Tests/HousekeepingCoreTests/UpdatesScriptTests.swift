import CryptoKit
import Foundation
import Testing
@testable import HousekeepingCore

/// The release scripts' safety gates: no signing without a Developer ID identity, and nothing sent to Apple
/// without both `HK_NOTARY_PROFILE` and `--submit`. A stub `xcrun` first on PATH records any call; these tests
/// never sign anything, never read the keychain and never reach the network.
@Suite("UpdatesScripts")
struct UpdatesScriptTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    static let developerID = "Developer ID Application: Test Person (ABCDE12345)"

    struct Run {
        let status: Int32
        let output: String
    }

    /// Runs a script with a clean environment, the stub `xcrun` first on PATH.
    func run(_ script: String, _ arguments: [String], env: [String: String], fixture: Fixture) throws -> Run {
        let bin = try fixture.dir("/stub-bin")
        let log = fixture.root.appendingPathComponent("xcrun.log").path
        let stub = bin.appendingPathComponent("xcrun")
        try "#!/bin/sh\necho \"$@\" >> '\(log)'\nexit 1\n".write(to: stub, atomically: true, encoding: .utf8)
        chmod(stub.path, 0o755)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [Self.repo.appendingPathComponent("scripts/\(script)").path] + arguments
        process.environment = ["PATH": "\(bin.path):/usr/bin:/bin:/usr/sbin:/sbin", "HOME": fixture.home.path,
                               "TMPDIR": fixture.root.path + "/"].merging(env) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    func xcrunCalls(_ fixture: Fixture) -> String {
        (try? String(contentsOf: fixture.root.appendingPathComponent("xcrun.log"), encoding: .utf8)) ?? ""
    }

    // MARK: sign-release.sh

    @Test func signingNeedsAnIdentity() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try run("sign-release.sh", [], env: [:], fixture: fixture)
        #expect(result.status == 1)
        #expect(result.output.contains("set HK_SIGN_IDENTITY") && result.output.contains("Nothing was built or signed"))
    }

    @Test(arguments: ["Apple Development: Test Person (ABCDE12345)", "Apple Distribution: Test", "-", "Test Person"])
    func signingNeedsADeveloperIDApplicationIdentity(_ identity: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try run("sign-release.sh", ["--dry-run"], env: ["HK_SIGN_IDENTITY": identity], fixture: fixture)
        #expect(result.status == 1)
        #expect(result.output.contains("must be a \"Developer ID Application: …\" identity"))
    }

    @Test(arguments: ["http://example.org/feed.json", "https://example.org/feed.json\"; rm -rf ~", "ftp://example.org/f"])
    func feedAddressMustBePlainHTTPS(_ feed: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try run("sign-release.sh", ["--dry-run"],
                             env: ["HK_SIGN_IDENTITY": Self.developerID, "HK_UPDATE_FEED_URL": feed], fixture: fixture)
        #expect(result.status == 1)
        #expect(result.output.contains("HK_UPDATE_FEED_URL must be a plain https:// address"))
    }

    @Test func dryRunSignsNestedCodeFirstAndChangesNothing() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let contents = "/dist/Housekeeper.app/Contents"
        let machO = try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        try fixture.file("\(contents)/MacOS/Housekeeper", contents: machO)
        try fixture.file("\(contents)/Helpers/hk tool", contents: machO)
        try fixture.file("\(contents)/Frameworks/Foo.framework/Versions/A/Foo", contents: machO)
        try fixture.file("\(contents)/Resources/notes.txt", contents: Data("not code".utf8))
        _ = try fixture.plist("\(contents)/Info.plist", ["CFBundleIdentifier": "app.housekeeping.mac", // the release gate checks it
                                                         "CFBundleExecutable": "Housekeeper", "HKUpdateFeedURL": ""])
        let app = fixture.resolve("/dist/Housekeeper.app")
        let before = try digest(app)

        let result = try run("sign-release.sh", ["--dry-run", "--app", app.path],
                             env: ["HK_SIGN_IDENTITY": Self.developerID,
                                   "HK_UPDATE_FEED_URL": "https://example.org/hk/update.json"], fixture: fixture)
        #expect(result.status == 0, "\(result.output)")
        let signs = result.output.split(separator: "\n").filter { $0.hasPrefix("would run: codesign --force") }
        #expect(signs.count == 4)
        #expect(signs.allSatisfy { $0.contains("--options runtime --timestamp") })
        #expect(signs.first?.hasSuffix("Versions/A/Foo") == true)
        #expect(signs.dropLast().contains { $0.hasSuffix("'\(app.path)/Contents/Helpers/hk tool'") })
        #expect(signs.dropLast().last?.hasSuffix("Foo.framework") == true)
        #expect(signs.last?.contains("--entitlements Resources/Housekeeper.entitlements \(app.path)") == true)
        #expect(!signs.contains { $0.hasSuffix("MacOS/Housekeeper") || $0.hasSuffix("notes.txt") })
        #expect(result.output.contains("Set :HKUpdateFeedURL https://example.org/hk/update.json"))
        #expect(try digest(app) == before)
        #expect(xcrunCalls(fixture).isEmpty)
    }

    @Test func entitlementsStayMinimal() throws {
        let url = Self.repo.appendingPathComponent("Resources/Housekeeper.entitlements")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let entitlements = try #require(plist as? [String: Any])
        // M24: Apple events for Empty Trash (Finder through osascript); its reason is in the file's comment.
        let allowed = ["com.apple.security.automation.apple-events"]
        #expect(entitlements.keys.sorted() == allowed,
                "every entitlement needs a reason in the file: \(entitlements.keys.sorted())")
        #expect(entitlements["com.apple.security.automation.apple-events"] as? Bool == true)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("TrashEmptier") && text.contains("NSAppleEventsUsageDescription"))
        let info = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: Self.repo.appendingPathComponent("Resources/Info.plist")), format: nil) as? [String: Any]
        #expect((info?["NSAppleEventsUsageDescription"] as? String)?.contains("Finder") == true)
    }

    // MARK: notarize.sh

    @Test func notarisationNeedsAProfile() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try run("notarize.sh", ["--submit"], env: [:], fixture: fixture)
        #expect(result.status == 1)
        #expect(result.output.contains("set HK_NOTARY_PROFILE") && result.output.contains("Nothing was sent to Apple"))
        #expect(xcrunCalls(fixture).isEmpty)
    }

    @Test(arguments: [[], ["--submit"]])
    func nothingIsSentForAnUnsignedApp(_ flags: [String]) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let app = try fixture.dir("/dist/Housekeeper.app")
        let result = try run("notarize.sh", flags + ["--app", app.path],
                             env: ["HK_NOTARY_PROFILE": "test-profile", "HK_SIGN_IDENTITY": Self.developerID],
                             fixture: fixture)
        #expect(result.status == 1)
        #expect(result.output.contains("not ready for notarisation. Nothing was sent to Apple."))
        #expect(result.output.contains("the app's signature doesn't verify"))
        #expect(xcrunCalls(fixture).isEmpty)
    }

    @Test func missingAppStopsBeforeAnything() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try run("notarize.sh", ["--submit", "--app", fixture.root.path + "/none.app"],
                             env: ["HK_NOTARY_PROFILE": "test-profile", "HK_SIGN_IDENTITY": Self.developerID],
                             fixture: fixture)
        #expect(result.status == 1 && result.output.contains("is missing"))
        #expect(xcrunCalls(fixture).isEmpty)
    }

    /// Contents and modification dates of every file below `root`.
    private func digest(_ root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        for case let url as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)! {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            let hash = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
            let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            result[url.path] = "\(hash) \(date?.timeIntervalSince1970 ?? 0)"
        }
        return result
    }
}
