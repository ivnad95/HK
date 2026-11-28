import Foundation
import Testing
@testable import HousekeepingCore

@Suite("UpdatesCheck")
struct UpdatesCheckTests {
    static let link = URL(string: "https://example.org/hk.dmg")!
    static func release(_ version: String, build: String? = nil, minimumSystem: String? = nil) -> ReleaseInfo {
        ReleaseInfo(version: version, build: build, minimumSystem: minimumSystem, downloadURL: link)
    }
    static let installed = InstalledVersion(version: "0.1.0", build: "47")
    static let sonoma = SystemVersion(14, 6)

    @Test(arguments: [
        ("0.2.0", nil, true), ("0.1.1", "1", true), ("0.1.0", "48", true), ("0.1.0", "47", false),
        ("0.1.0", "46", false), ("0.1.0", nil, false), ("0.0.9", "999", false), ("0.1", "47", false),
        ("0.2.0b1", nil, true), ("0.1.0b1", "99", false), ("v0.2", nil, true),
    ] as [(String, String?, Bool)])
    func newerOnlyWhenVersionOrBuildIsHigher(_ version: String, _ build: String?, _ newer: Bool) {
        #expect(ReleaseVerdict.isNewer(Self.release(version, build: build), than: Self.installed) == newer)
    }

    @Test func neverOffersADowngrade() {
        let verdict = ReleaseVerdict.judge(Self.release("0.0.5"), installed: Self.installed, system: Self.sonoma)
        #expect(verdict == .upToDate(latest: Self.release("0.0.5")))
    }

    @Test func newerReleaseIsAvailable() {
        let new = Self.release("0.2.0", minimumSystem: "14.0")
        #expect(ReleaseVerdict.judge(new, installed: Self.installed, system: Self.sonoma) == .available(new))
        #expect(ReleaseVerdict.judge(new, installed: Self.installed, system: Self.sonoma).release == new)
    }

    @Test func tooNewForThisMacIsNotDownloadable() {
        let new = Self.release("0.2.0", minimumSystem: "15.1")
        #expect(ReleaseVerdict.judge(new, installed: Self.installed, system: Self.sonoma)
            == .needsNewerSystem(new, required: "15.1"))
        #expect(ReleaseVerdict.judge(new, installed: Self.installed, system: SystemVersion(15, 1)) == .available(new))
    }

    @Test(arguments: [("14", true), ("14.6", true), ("14.6.1", false), ("14.7", false), ("13.0", true),
                      ("15", false), ("9.9.9", true)])
    func systemRequirement(_ minimum: String, _ satisfied: Bool) {
        #expect(SystemVersion(14, 6).satisfies(minimum) == satisfied)
    }

    @Test func installedVersionFromInfoDictionary() {
        #expect(InstalledVersion.from(infoDictionary: nil) == nil)
        #expect(InstalledVersion.from(infoDictionary: ["CFBundleVersion": "3"]) == nil)
        #expect(InstalledVersion.from(infoDictionary: ["CFBundleShortVersionString": "1.2", "CFBundleVersion": "3"])
            == InstalledVersion(version: "1.2", build: "3"))
        #expect(InstalledVersion.from(infoDictionary: ["CFBundleShortVersionString": "1.2", "CFBundleVersion": ""])?.display
            == "1.2")
    }
}

@Suite("UpdatesSchedule")
struct UpdatesScheduleTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let hour: TimeInterval = 3600

    @Test func offMeansNeverAutomatic() {
        #expect(!ReleaseCheckSchedule.isDue(autoCheck: false, lastCheck: nil, now: now))
        #expect(!ReleaseCheckSchedule.isDue(autoCheck: false, lastCheck: now.addingTimeInterval(-90 * 24 * hour), now: now))
        #expect(ReleaseCheckSchedule.nextCheck(autoCheck: false, lastCheck: nil, now: now) == nil)
    }

    @Test func atMostDaily() {
        #expect(ReleaseCheckSchedule.isDue(autoCheck: true, lastCheck: nil, now: now))
        #expect(!ReleaseCheckSchedule.isDue(autoCheck: true, lastCheck: now, now: now))
        #expect(!ReleaseCheckSchedule.isDue(autoCheck: true, lastCheck: now.addingTimeInterval(-23.9 * hour), now: now))
        #expect(ReleaseCheckSchedule.isDue(autoCheck: true, lastCheck: now.addingTimeInterval(-24 * hour), now: now))
        #expect(ReleaseCheckSchedule.nextCheck(autoCheck: true, lastCheck: now.addingTimeInterval(-2 * hour), now: now)
            == now.addingTimeInterval(22 * hour))
    }

    @Test func clockTurnedBackDoesNotBlockChecksForever() {
        #expect(!ReleaseCheckSchedule.isDue(autoCheck: true, lastCheck: now.addingTimeInterval(0.5 * hour), now: now))
        #expect(ReleaseCheckSchedule.isDue(autoCheck: true, lastCheck: now.addingTimeInterval(30 * 24 * hour), now: now))
    }

    @Test func settingsDefaultsAreOffAndDecodeFromOldFiles() throws {
        #expect(!AppSettings().autoCheckUpdates && AppSettings().lastUpdateCheck == nil)
        let old = try JSONFile.decoder.decode(AppSettings.self, from: Data(#"{"reduceMotion": true}"#.utf8))
        #expect(!old.autoCheckUpdates && old.lastUpdateCheck == nil)
    }
}

@Suite("UpdatesChecker")
struct UpdatesCheckerTests {
    static let installed = InstalledVersion(version: "0.1.0", build: "47")

    func check(_ feed: String?, installed: InstalledVersion? = installed) async throws -> ReleaseCheckResult {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var location = ReleaseFeedLocation.notConfigured
        if let feed {
            let file = try fixture.file("/feeds/feed.json", contents: Data(feed.utf8))
            location = ReleaseFeedLocation.validate(file.absoluteString, roots: fixture.roots)
        }
        return await ReleaseChecker(fetcher: ReleaseFeedFetcher(roots: fixture.roots))
            .check(location, installed: installed, system: SystemVersion(14, 0))
    }

    @Test func findsANewerRelease() async throws {
        let result = try await check(#"{"version": "0.2.0", "build": 60, "downloadURL": "https://example.org/hk.dmg"}"#)
        guard case .verdict(.available(let release)) = result else {
            Issue.record("expected an available release, got \(result)")
            return
        }
        #expect(release.version == "0.2.0" && release.build == "60")
    }

    @Test func upToDate() async throws {
        let result = try await check(#"{"version": "0.1.0", "build": "47", "downloadURL": "https://example.org/hk.dmg"}"#)
        guard case .verdict(.upToDate) = result else {
            Issue.record("expected up to date, got \(result)")
            return
        }
    }

    @Test func brokenFeedsAreReportedNotShown() async throws {
        #expect(try await check("<html>") == .failed(ReleaseFeedError.notJSON.description))
        #expect(try await check(#"{"version": "9.0", "downloadURL": "http://example.org/hk.dmg"}"#)
            == .failed(ReleaseFeedError.invalid("downloadURL", "must start with https://").description))
    }

    @Test func notConfiguredAndUnversionedBuilds() async throws {
        #expect(try await check(nil) == .notConfigured)
        guard case .failed = try await check(#"{"version": "1.0", "downloadURL": "https://e.org/a"}"#, installed: nil) else {
            Issue.record("a build without a version can't be compared")
            return
        }
    }

    @Test func aCheckWritesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try fixture.file("/feeds/feed.json", contents: Data(#"{"version": "2.0", "downloadURL": "https://e.org/a"}"#.utf8))
        let before = try snapshot(fixture.root)
        _ = await ReleaseChecker(fetcher: ReleaseFeedFetcher(roots: fixture.roots))
            .check(.local(file), installed: Self.installed, system: SystemVersion(14, 0))
        #expect(try snapshot(fixture.root) == before)
    }

    private func snapshot(_ root: URL) throws -> [String: Date] {
        var result: [String: Date] = [:]
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        for case let url as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)! {
            result[url.path] = try url.resourceValues(forKeys: Set(keys)).contentModificationDate
        }
        return result
    }
}

@Suite("UpdatesStore")
struct UpdatesStoreTests {
    @Test func roundTrip() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let release = ReleaseInfo(version: "0.2.0", build: "60", minimumSystem: "14.0",
                                  published: Date(timeIntervalSince1970: 1_800_000_000), notes: "Notes",
                                  downloadURL: URL(string: "https://example.org/hk.dmg")!)
        let record = ReleaseCheckRecord(checkedAt: Date(timeIntervalSince1970: 1_800_000_100), latest: release)
        let store = ReleaseCheckStore(roots: fixture.roots)
        #expect(store.record == nil && store.lastError == nil)
        store.save(record)
        #expect(store.lastError == nil)
        #expect(ReleaseCheckStore(roots: fixture.roots).record == record)
    }

    @Test func corruptFileIsKeptAsideAndReported() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = fixture.roots.appData.appendingPathComponent("update-check.json")
        try fixture.file(file.path.replacingOccurrences(of: fixture.root.path, with: ""), contents: Data("{oops".utf8))
        let store = ReleaseCheckStore(roots: fixture.roots)
        #expect(store.record == nil)
        #expect(store.lastError?.contains("update-check.json") == true)
        let kept = try FileManager.default.contentsOfDirectory(atPath: fixture.roots.appData.path)
        #expect(kept.contains { $0.hasPrefix("update-check.corrupt-") })
    }
}
