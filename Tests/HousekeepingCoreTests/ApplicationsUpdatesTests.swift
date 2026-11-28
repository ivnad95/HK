import Foundation
import Testing
@testable import HousekeepingCore

@Suite("ApplicationsUpdates")
struct ApplicationsUpdatesTests {
    static let appcast = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
          <channel>
            <title>Inkwell Changelog</title>
            <link>https://inkwell.example/</link>
            <item>
              <title>Version 3.2</title>
              <link>https://inkwell.example/download</link>
              <sparkle:version>320</sparkle:version>
              <sparkle:shortVersionString>3.2</sparkle:shortVersionString>
              <sparkle:releaseNotesLink>https://inkwell.example/notes/3.2</sparkle:releaseNotesLink>
              <pubDate>Wed, 08 Oct 2026 10:30:00 +0000</pubDate>
              <description><![CDATA[<h2>New</h2><ul><li>Faster export</li><li>Fixes &amp; polish</li></ul>]]></description>
              <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
              <enclosure url="https://inkwell.example/Inkwell-3.2.zip" length="48213000" type="application/octet-stream" sparkle:edSignature="abc"/>
            </item>
            <item>
              <title>Version 3.3 beta</title>
              <sparkle:channel>beta</sparkle:channel>
              <enclosure url="https://inkwell.example/Inkwell-3.3b1.zip" sparkle:version="331" sparkle:shortVersionString="3.3b1" length="1"/>
            </item>
            <item>
              <title>Version 4.0</title>
              <sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>
              <enclosure url="https://inkwell.example/Inkwell-4.0.zip" sparkle:version="400" sparkle:shortVersionString="4.0" length="1"/>
            </item>
            <item>
              <title>Version 3.1</title>
              <pubDate>Mon, 1 Sep 2026 08:00:00 GMT</pubDate>
              <enclosure url="https://inkwell.example/Inkwell-3.1.zip" sparkle:version="310" sparkle:shortVersionString="3.1" length="47000000"/>
            </item>
          </channel>
        </rss>
        """

    @Test(arguments: [
        ("1.0", "1.0.1", ComparisonResult.orderedAscending), ("1.10", "1.9", .orderedDescending),
        ("1.0", "1.0.0", .orderedSame), ("1.0b1", "1.0", .orderedAscending), ("1.0b2", "1.0b1", .orderedDescending),
        ("1.0rc1", "1.0b9", .orderedDescending), ("2.0", "1.99.9", .orderedDescending), ("100", "99", .orderedDescending),
        ("4521", "4600", .orderedAscending), ("1.0.1", "1.0b1", .orderedDescending), ("v2.1", "2.1", .orderedSame),
        ("3.2 (320)", "3.2 (310)", .orderedDescending), ("007", "7", .orderedSame), ("", "1", .orderedAscending),
        ("12345678901234567890", "12345678901234567891", .orderedAscending),
    ])
    func versionComparison(_ lhs: String, _ rhs: String, _ expected: ComparisonResult) {
        #expect(VersionComparator.compare(lhs, rhs) == expected)
        let mirrored: ComparisonResult = expected == .orderedSame ? .orderedSame
            : (expected == .orderedAscending ? .orderedDescending : .orderedAscending)
        #expect(VersionComparator.compare(rhs, lhs) == mirrored)
    }

    @Test func parsesAppcast() throws {
        let items = try Appcast.parse(Data(Self.appcast.utf8))
        #expect(items.count == 4)
        let first = items[0]
        #expect(first.version == "320" && first.shortVersion == "3.2")
        #expect(first.length == 48_213_000)
        #expect(first.downloadURL?.absoluteString == "https://inkwell.example/Inkwell-3.2.zip")
        #expect(first.releaseNotesURL?.absoluteString == "https://inkwell.example/notes/3.2")
        #expect(first.infoURL?.absoluteString == "https://inkwell.example/download")
        #expect(first.notes == "New\n• Faster export\n• Fixes & polish")
        #expect(first.date == Date(timeIntervalSince1970: 1_791_455_400))
        #expect(items[1].channel == "beta" && items[1].version == "331") // from enclosure attributes
        #expect(items[3].date != nil) // "GMT" and a one-digit day

        let newest = try #require(Appcast.newest(items, systemVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 6, patchVersion: 0)))
        #expect(newest.shortVersion == "3.2") // beta channel and macOS 99 releases are skipped
        #expect(Appcast.isUpdate(newest, build: "310", version: "3.1"))
        #expect(!Appcast.isUpdate(newest, build: "320", version: "3.2"))
        #expect(Appcast.isUpdate(newest, build: nil, version: "3.1.9"))
        // Older macOS: 3.2 needs 13.0, so only 3.1 qualifies.
        #expect(Appcast.newest(items, systemVersion: OperatingSystemVersion(majorVersion: 12, minorVersion: 0, patchVersion: 0))?.shortVersion == "3.1")
    }

    @Test func malformedAndEmptyFeeds() {
        #expect(throws: AppcastError.self) { try Appcast.parse(Data("<rss><channel><item>".utf8)) }
        #expect(throws: AppcastError.self) { try Appcast.parse(Data("<rss><channel></channel></rss>".utf8)) }
        let xhtml = "<rss><channel><item><sparkle:version>2</sparkle:version><description><p>One <b>bold</b> fix</p></description></item></channel></rss>"
        #expect((try? Appcast.parse(Data(xhtml.utf8)))?.first?.notes == "One bold fix")
    }

    @Test func parsesBrewOutdatedJSON() throws {
        let json = """
            {"formulae":[{"name":"wget","installed_versions":["1.24"],"current_version":"1.25"}],
             "casks":[{"name":"google-chrome","installed_versions":["129.0"],"current_version":"130.0","pinned":false,"pinned_version":null},
                      {"name":"firefox@beta","installed_versions":"131.0b1","current_version":"131.0b4"},
                      {"name":"some-cli","installed_versions":[],"current_version":"2.0"}]}
            """
        let casks = try Homebrew.parseOutdated(Data(json.utf8))
        #expect(casks == [HomebrewCask(token: "google-chrome", installedVersion: "129.0", currentVersion: "130.0"),
                          HomebrewCask(token: "firefox@beta", installedVersion: "131.0b1", currentVersion: "131.0b4"),
                          HomebrewCask(token: "some-cli", installedVersion: nil, currentVersion: "2.0")])
        #expect(casks[0].pageURL?.absoluteString == "https://formulae.brew.sh/cask/google-chrome")
        #expect(throws: (any Error).self) { try Homebrew.parseOutdated(Data("[]".utf8)) }

        func app(_ name: String) -> AppRecord {
            AppRecord(url: URL(fileURLWithPath: "/Applications/\(name).app"), allowedRoot: URL(fileURLWithPath: "/Applications"),
                      name: name, bundleID: nil)
        }
        #expect(Homebrew.cask(for: app("Google Chrome"), in: casks)?.token == "google-chrome")
        #expect(Homebrew.cask(for: app("Firefox"), in: casks)?.token == "firefox@beta")
        #expect(Homebrew.cask(for: app("Chrome"), in: casks) == nil)
    }

    @Test func checkerCombinesSources() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let brew = try fx.file("/opt/homebrew/bin/brew", bytes: 10)
        chmod(brew.path, 0o755)
        func app(_ name: String, feed: String?, build: String, store: Bool = false) -> AppRecord {
            AppRecord(url: fx.resolve("/Applications/\(name).app"), allowedRoot: fx.resolve("/Applications"), name: name,
                      bundleID: "com.example.\(name.lowercased())", version: "3.1", build: build,
                      sparkleFeed: feed.flatMap(URL.init(string:)), isAppStore: store)
        }
        let apps = [app("Inkwell", feed: "https://feeds.example/inkwell.xml", build: "310"),
                    app("Current", feed: "https://feeds.example/current.xml", build: "320"),
                    app("Broken", feed: "https://feeds.example/broken.xml", build: "1"),
                    app("Storefront", feed: nil, build: "1", store: true),
                    app("Google Chrome", feed: nil, build: "1")]
        let runner = RecordingCommandRunner { _, _ in
            CommandResult(status: 0, stdout: #"{"casks":[{"name":"google-chrome","installed_versions":["129.0"],"current_version":"130.0"},{"name":"inkwell","installed_versions":["3.1"],"current_version":"3.2"},{"name":"orphan-cli","installed_versions":["1"],"current_version":"2"}]}"#, stderr: "")
        }
        let checker = UpdateChecker(roots: fx.roots, runner: runner) { url in
            if url.lastPathComponent == "broken.xml" { throw URLError(.cannotFindHost) }
            return Data(Self.appcast.utf8)
        }
        let report = await checker.check(apps)
        #expect(report.updates.map(\.name) == ["Google Chrome", "Inkwell", "orphan-cli"])
        let inkwell = try #require(report.updates.first { $0.name == "Inkwell" })
        #expect(inkwell.source == .sparkle && inkwell.currentVersion == "3.1" && inkwell.newVersion == "3.2")
        #expect(inkwell.size == 48_213_000 && inkwell.link?.absoluteString == "https://inkwell.example/download")
        #expect(report.updates.first { $0.name == "Google Chrome" }?.source == .homebrew)
        #expect(report.upToDate == ["Current"])
        #expect(report.failures.map(\.name) == ["Broken"])
        #expect(report.appStoreApps.map(\.name) == ["Storefront"])
        #expect(runner.calls == [["/usr/bin/env", "HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ENV_HINTS=1", brew.path,
                                  "outdated", "--cask", "--json=v2"]])
    }

    @Test func noBrewNoCommand() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner()
        let report = await UpdateChecker(roots: fx.roots, runner: runner) { _ in Data() }.check([])
        #expect(report.homebrew == nil && runner.calls.isEmpty)
    }

    @Test func webFetchRefusesLocalFilesOutsideDevelopmentRoots() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let feed = try fx.file("/feeds/inkwell.xml", contents: Data(Self.appcast.utf8))
        let data = try await UpdateChecker.webFetch(roots: fx.roots)(feed)
        #expect(data.count == Self.appcast.utf8.count)
        await #expect(throws: (any Error).self) { try await UpdateChecker.webFetch(roots: .system)(feed) }
        await #expect(throws: (any Error).self) {
            try await UpdateChecker.webFetch(roots: fx.roots)(URL(fileURLWithPath: "/etc/hosts"))
        }
        await #expect(throws: (any Error).self) {
            try await UpdateChecker.webFetch(roots: fx.roots)(URL(string: "ftp://example.com/feed.xml")!)
        }
    }
}
