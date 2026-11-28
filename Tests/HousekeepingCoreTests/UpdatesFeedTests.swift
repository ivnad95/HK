import Foundation
import Testing
@testable import HousekeepingCore

@Suite("UpdatesFeed")
struct UpdatesFeedTests {
    static let full = """
        {
          "version": "0.2.0",
          "build": "60",
          "minimumSystem": "14.0",
          "published": "2026-11-02T09:00:00Z",
          "notes": "Update checks in Settings.\\nFaster duplicate scans.",
          "downloadURL": "https://example.org/housekeeper/Housekeeper-0.2.0.dmg",
          "somethingNew": true
        }
        """

    static func json(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    static let link = "https://example.org/hk.dmg"

    @Test func parsesEveryField() throws {
        let release = try ReleaseFeed.parse(Data(Self.full.utf8))
        #expect(release.version == "0.2.0")
        #expect(release.build == "60")
        #expect(release.minimumSystem == "14.0")
        #expect(release.published == ISO8601DateFormatter().date(from: "2026-11-02T09:00:00Z"))
        #expect(release.notes == "Update checks in Settings.\nFaster duplicate scans.")
        #expect(release.downloadURL.absoluteString == "https://example.org/housekeeper/Housekeeper-0.2.0.dmg")
    }

    @Test func onlyVersionAndLinkAreRequired() throws {
        let release = try ReleaseFeed.parse(Self.json(["version": "1.0", "downloadURL": Self.link]))
        #expect(release.build == nil && release.minimumSystem == nil && release.published == nil && release.notes.isEmpty)
    }

    @Test func numericBuildAndNullsAreAccepted() throws {
        let release = try ReleaseFeed.parse(Self.json(["version": "1.0", "build": 52, "notes": NSNull(),
                                                       "published": NSNull(), "downloadURL": Self.link]))
        #expect(release.build == "52")
        #expect(release.notes.isEmpty)
    }

    @Test(arguments: [
        ("2026-11-02", true), ("2026-11-02T09:00:00.250Z", true), ("2026-11-02T09:00:00+01:00", true),
        ("2 Nov 2026", false), ("yesterday", false),
    ])
    func publishedDates(_ text: String, _ valid: Bool) {
        let result = Result { () throws(ReleaseFeedError) in
            try ReleaseFeed.parse(Self.json(["version": "1.0", "published": text, "downloadURL": Self.link]))
        }
        #expect(((try? result.get().published) != nil) == valid)
        if !valid { #expect(throws: ReleaseFeedError.invalid("published", "isn't an ISO 8601 date")) { try result.get() } }
    }

    @Test(arguments: [
        ("http://example.org/hk.dmg", "must start with https://"),
        ("javascript:alert(1)", "must start with https://"),
        ("file:///Applications/Housekeeper.app", "must start with https://"),
        ("x-apple.systempreferences:com.apple.preference.security", "must start with https://"),
        ("https://user:secret@example.org/hk.dmg", "must not contain a user name"),
        ("https://trusted.example@evil.example/hk.dmg", "must not contain a user name"),
        ("https:///no-host", "has no host"),
    ])
    func refusesUnsafeDownloadLinks(_ link: String, _ reason: String) {
        #expect(throws: ReleaseFeedError.invalid("downloadURL", reason)) {
            try ReleaseFeed.parse(Self.json(["version": "1.0", "downloadURL": link]))
        }
    }

    @Test(arguments: ["not a link", "", "//example.org/hk.dmg", "https//example.org"])
    func refusesThingsThatAreNotLinks(_ link: String) {
        let result = Result { () throws(ReleaseFeedError) in
            try ReleaseFeed.parse(Self.json(["version": "1.0", "downloadURL": link]))
        }
        guard case .failure(.invalid("downloadURL", _)) = result else {
            Issue.record("\(link) was accepted or failed oddly: \(result)")
            return
        }
    }

    @Test func missingFieldsAreNamed() {
        #expect(throws: ReleaseFeedError.missing("version")) { try ReleaseFeed.parse(Self.json(["downloadURL": Self.link])) }
        #expect(throws: ReleaseFeedError.missing("downloadURL")) { try ReleaseFeed.parse(Self.json(["version": "1.0"])) }
        #expect(throws: ReleaseFeedError.missing("version")) {
            try ReleaseFeed.parse(Self.json(["version": "  ", "downloadURL": Self.link]))
        }
    }

    @Test(arguments: ["1.0<script>", "latest", "1.0 beta", String(repeating: "1", count: 41), "１.０"])
    func refusesOddVersions(_ version: String) {
        #expect(throws: ReleaseFeedError.self) {
            try ReleaseFeed.parse(Self.json(["version": version, "downloadURL": Self.link]))
        }
    }

    @Test func refusesOddBuildsAndSystems() {
        #expect(throws: ReleaseFeedError.invalid("build", "isn't text")) {
            try ReleaseFeed.parse(Self.json(["version": "1.0", "build": true, "downloadURL": Self.link]))
        }
        #expect(throws: ReleaseFeedError.invalid("build", "isn't text")) {
            try ReleaseFeed.parse(Self.json(["version": "1.0", "build": -3, "downloadURL": Self.link]))
        }
        for system in ["fourteen", "14..0", "14.0.0.1", "1234"] {
            #expect(throws: ReleaseFeedError.invalid("minimumSystem", "isn't a macOS version like 14.0")) {
                try ReleaseFeed.parse(Self.json(["version": "1.0", "minimumSystem": system, "downloadURL": Self.link]))
            }
        }
        #expect(throws: ReleaseFeedError.invalid("notes", "isn't text")) {
            try ReleaseFeed.parse(Self.json(["version": "1.0", "notes": ["a"], "downloadURL": Self.link]))
        }
    }

    @Test func notJSONOrNotAnObject() {
        #expect(throws: ReleaseFeedError.notJSON) { try ReleaseFeed.parse(Data("<rss/>".utf8)) }
        #expect(throws: ReleaseFeedError.notJSON) { try ReleaseFeed.parse(Data("[1, 2]".utf8)) }
        #expect(throws: ReleaseFeedError.notJSON) { try ReleaseFeed.parse(Data()) }
    }

    @Test func refusesOversizedFeeds() {
        let padding = String(repeating: " ", count: ReleaseFeed.maxBytes)
        let data = Data("{\"version\": \"1.0\", \"downloadURL\": \"\(Self.link)\"}\(padding)".utf8)
        #expect(throws: ReleaseFeedError.tooLarge) { try ReleaseFeed.parse(data) }
    }

    @Test func notesArePlainTextWithoutControlCharacters() throws {
        let raw = "Line one\r\nLine\u{0007} two\u{202E}txt.exe\tend"
        let release = try ReleaseFeed.parse(Self.json(["version": "1.0", "notes": raw, "downloadURL": Self.link]))
        #expect(release.notes == "Line one\nLine twotxt.exe\tend")
    }

    @Test func longNotesAreCapped() throws {
        let raw = String(repeating: "a", count: ReleaseFeed.maxNotesLength + 500)
        let release = try ReleaseFeed.parse(Self.json(["version": "1.0", "notes": raw, "downloadURL": Self.link]))
        #expect(release.notes.count == ReleaseFeed.maxNotesLength + 1)
        #expect(release.notes.hasSuffix("…"))
    }
}

@Suite("UpdatesLocation")
struct UpdatesLocationTests {
    @Test func emptyOrMissingMeansNotConfigured() {
        for value: Any? in [nil, "", "   \n"] {
            #expect(ReleaseFeedLocation.resolve(infoValue: value, environment: [:], roots: .system) == .notConfigured)
        }
    }

    @Test func shippedInfoFragmentLeavesTheFeedEmpty() throws {
        let fragment = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Info.d/30-updates.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: fragment), format: nil)
        let value = (plist as? [String: Any])?[ReleaseFeedLocation.infoKey]
        #expect(value as? String == "")
        #expect(ReleaseFeedLocation.resolve(infoValue: value, environment: [:], roots: .system) == .notConfigured)
    }

    @Test func httpsIsAccepted() {
        let location = ReleaseFeedLocation.resolve(infoValue: " https://example.org/hk/feed.json ", environment: [:], roots: .system)
        #expect(location == .remote(URL(string: "https://example.org/hk/feed.json")!))
        #expect(location.host == "example.org")
    }

    @Test(arguments: ["http://example.org/feed.json", "HTTP://example.org/feed.json", "ftp://example.org/feed.json",
                      "feed.json", "https://user@example.org/feed.json", "https:///feed.json"])
    func everythingElseIsRefused(_ value: String) {
        let location = ReleaseFeedLocation.resolve(infoValue: value, environment: [:], roots: .system)
        guard case .invalid = location else {
            Issue.record("expected \(value) to be refused, got \(location)")
            return
        }
    }

    @Test func nonTextInfoValueIsRefused() {
        #expect(ReleaseFeedLocation.resolve(infoValue: 42, environment: [:], roots: .system)
            == .invalid("The update address in Info.plist isn't text."))
    }

    @Test func fileFeedsAreRefusedOutsideDevelopment() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let feed = try fixture.file("/feeds/feed.json", contents: Data("{}".utf8))
        let location = ReleaseFeedLocation.resolve(infoValue: feed.absoluteString, environment: [:], roots: .system)
        guard case .invalid = location else {
            Issue.record("a file feed must not be read without HK_ROOT, got \(location)")
            return
        }
    }

    @Test func fileFeedsInsideTheFixtureAreAccepted() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let feed = try fixture.file("/feeds/feed.json", contents: Data("{}".utf8))
        #expect(ReleaseFeedLocation.resolve(infoValue: feed.absoluteString, environment: [:], roots: fixture.roots)
            == .local(feed))
    }

    @Test func fileFeedsMayNotEscapeTheFixture() throws {
        let fixture = try Fixture()
        let outside = try Fixture()
        defer { fixture.remove(); outside.remove() }
        let elsewhere = try outside.file("/feed.json", contents: Data("{}".utf8))
        let link = try fixture.symlink("/feeds/link.json", to: elsewhere.path)
        let dotdot = fixture.root.path + "/feeds/../../" + outside.root.lastPathComponent + "/feed.json"
        for candidate in [elsewhere.absoluteString, link.absoluteString, URL(fileURLWithPath: dotdot).absoluteString,
                          "file://" + fixture.root.path] {
            let location = ReleaseFeedLocation.resolve(infoValue: candidate, environment: [:], roots: fixture.roots)
            guard case .invalid = location else {
                Issue.record("\(candidate) escaped the fixture: \(location)")
                continue
            }
        }
    }

    @Test func developmentOverrideNeedsHKRoot() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let feed = try fixture.file("/feeds/feed.json", contents: Data("{}".utf8))
        let env = [ReleaseFeedLocation.developmentOverrideKey: feed.absoluteString]
        // Real roots: the variable is ignored, the Info.plist value wins.
        #expect(ReleaseFeedLocation.resolve(infoValue: "", environment: env, roots: .system) == .notConfigured)
        #expect(ReleaseFeedLocation.resolve(infoValue: "https://example.org/f.json", environment: env, roots: .system)
            == .remote(URL(string: "https://example.org/f.json")!))
        // Fixture roots: the override is used (and still validated).
        #expect(ReleaseFeedLocation.resolve(infoValue: "", environment: env, roots: fixture.roots) == .local(feed))
        let insecure = [ReleaseFeedLocation.developmentOverrideKey: "http://example.org/f.json"]
        #expect(ReleaseFeedLocation.resolve(infoValue: "", environment: insecure, roots: fixture.roots)
            == .invalid("The update address must use HTTPS."))
    }
}

@Test func sparkleNeedsHTTPSAndARealEd25519PublicKey() {
    let key = Data(repeating: 7, count: 32).base64EncodedString()
    #expect(SparkleUpdateConfiguration(info: ["SUFeedURL": "https://example.org/appcast.xml", "SUPublicEDKey": key]) != nil)
    #expect(SparkleUpdateConfiguration(info: ["SUFeedURL": "http://example.org/appcast.xml", "SUPublicEDKey": key]) == nil)
    #expect(SparkleUpdateConfiguration(info: ["SUFeedURL": "https://example.org/appcast.xml", "SUPublicEDKey": "bad"]) == nil)
    #expect(SparkleUpdateConfiguration(info: ["SUFeedURL": "https://example.org/appcast.xml"]) == nil)
}
