import Foundation
import SQLite3
import Testing
@testable import HousekeepingCore

/// Test-only: builds fixture SQLite databases (writes go to the temp fixture only).
enum FixtureDB {
    static func create(_ url: URL, _ statements: [String]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(db) }
        for sql in statements {
            var error: UnsafeMutablePointer<CChar>?
            if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
                let message = error.map { String(cString: $0) } ?? "?"
                sqlite3_free(error)
                throw NSError(domain: "FixtureDB", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
            }
        }
    }
}

@Suite("Protection · browsers")
struct ProtectionBrowserTests {
    static let chromeRoot = "~/Library/Application Support/Google/Chrome"
    static let firefoxRoot = "~/Library/Application Support/Firefox"

    // MARK: Profile discovery

    @Test func chromeProfilesFromLocalStateAndFolders() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let root = try fx.dir(Self.chromeRoot)
        let state = ["profile": ["info_cache": ["Default": ["name": "Personal"], "Profile 1": ["name": "Work"],
                                                "../escape": ["name": "Nope"], "Profile 9": ["name": "Deleted"]]]]
        try fx.file(Self.chromeRoot + "/Local State", contents: try JSONSerialization.data(withJSONObject: state))
        for folder in ["Default", "Profile 1", "Profile 2", "System Profile", "Crashpad"] { try fx.dir(Self.chromeRoot + "/" + folder) }
        let profiles = BrowserProfiles.chrome(root)
        #expect(profiles.map(\.name) == ["Personal", "Work", "Profile 2"])
        #expect(profiles.map { $0.folder.lastPathComponent } == ["Default", "Profile 1", "Profile 2"])
    }

    @Test func firefoxProfilesFromINI() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let root = try fx.dir(Self.firefoxRoot)
        try fx.dir(Self.firefoxRoot + "/Profiles/abcd.default-release")
        try fx.dir("~/Elsewhere/ff-profile")
        let absolute = fx.roots.home.path.replacingOccurrences(of: fx.root.path, with: "") + "/Elsewhere/ff-profile"
        try fx.file(Self.firefoxRoot + "/profiles.ini", contents: Data("""
            [Install4F96D1932A9F858E]
            Default=Profiles/abcd.default-release

            [Profile0]
            Name=default-release
            IsRelative=1
            Path=Profiles/abcd.default-release

            [Profile1]
            Name=elsewhere
            IsRelative=0
            Path=\(absolute)

            [Profile2]
            Name=escape
            IsRelative=1
            Path=../../../../..

            [Profile3]
            Name=gone
            IsRelative=1
            Path=Profiles/missing

            [General]
            StartWithLastProfile=1
            """.utf8))
        let profiles = BrowserProfiles.firefox(root, roots: fx.roots)
        #expect(profiles.map(\.name) == ["default-release", "elsewhere"])
        #expect(profiles[1].folder.path == fx.resolve("~/Elsewhere/ff-profile").path)
    }

    @Test func firefoxFallsBackToProfilesFolder() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let root = try fx.dir(Self.firefoxRoot)
        try fx.dir(Self.firefoxRoot + "/Profiles/x.default")
        #expect(BrowserProfiles.firefox(root, roots: fx.roots).map(\.name) == ["x.default"])
    }

    // MARK: Traces

    @Test func chromeTracesCountAndGroupSharedFiles() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let profile = Self.chromeRoot + "/Default"
        try FixtureDB.create(fx.resolve(profile + "/History"), [
            "CREATE TABLE urls(id INTEGER PRIMARY KEY, url TEXT)", "CREATE TABLE downloads(id INTEGER PRIMARY KEY)",
            "CREATE TABLE keyword_search_terms(term TEXT)",
            "INSERT INTO urls(url) VALUES ('a'),('b'),('c')", "INSERT INTO downloads VALUES (1)",
            "INSERT INTO keyword_search_terms VALUES ('x'),('y')",
        ])
        try fx.file(profile + "/History-journal", bytes: 10)
        try fx.file(profile + "/Visited Links", bytes: 10)
        try FixtureDB.create(fx.resolve(profile + "/Network/Cookies"), [
            "CREATE TABLE cookies(name TEXT)", "INSERT INTO cookies VALUES ('a'),('b')"])
        try FixtureDB.create(fx.resolve(profile + "/Login Data"), [
            "CREATE TABLE logins(origin TEXT)", "INSERT INTO logins VALUES ('a'),('b'),('c'),('d')"])
        try fx.file(profile + "/Sessions/Session_1", bytes: 10)
        try fx.file(profile + "/Sessions/Tabs_1", bytes: 10)

        let reports = BrowserTraceBuilder(roots: fx.roots).reports()
        #expect(reports.map(\.browser) == [.chrome]) // Safari and Firefox are absent → hidden
        let traces = Dictionary(uniqueKeysWithValues: try #require(reports.first).traces.map { ($0.id, $0) })

        let history = try #require(traces["chrome/Default/history"])
        #expect(history.kinds == [.history, .downloads, .searchQueries])
        #expect(history.countText == "3 sites · 1 download · 2 searches")
        #expect(Set(history.files.map { $0.url.lastPathComponent }) == ["History", "History-journal", "Visited Links"])
        #expect(history.note?.contains("one database") == true && history.canSelect)

        #expect(traces["chrome/Default/cookies"]?.countText == "2 cookies")
        #expect(traces["chrome/Default/session"]?.countText == "2 session files")

        let autofill = try #require(traces["chrome/Default/autofill"])
        #expect(autofill.files.isEmpty && autofill.countText == "0 items" && !autofill.canSelect && autofill.isEmpty)

        let passwords = try #require(traces["chrome/Default/passwords"])
        #expect(passwords.countText == "4 saved passwords")
        #expect(!passwords.removable && !passwords.canSelect && passwords.files.isEmpty)
    }

    @Test func firefoxPlacesIsListOnlyAndFormsGroupSearches() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file(Self.firefoxRoot + "/profiles.ini", contents: Data("[Profile0]\nName=main\nIsRelative=1\nPath=Profiles/p.main\n".utf8))
        let profile = Self.firefoxRoot + "/Profiles/p.main"
        try FixtureDB.create(fx.resolve(profile + "/places.sqlite"), [
            "CREATE TABLE moz_historyvisits(id INTEGER)", "INSERT INTO moz_historyvisits VALUES (1),(2)",
            "CREATE TABLE moz_anno_attributes(id INTEGER, name TEXT)", "CREATE TABLE moz_annos(anno_attribute_id INTEGER)",
            "INSERT INTO moz_anno_attributes VALUES (7, 'downloads/destinationFileURI')", "INSERT INTO moz_annos VALUES (7)",
        ])
        try FixtureDB.create(fx.resolve(profile + "/formhistory.sqlite"), [
            "CREATE TABLE moz_formhistory(fieldname TEXT)",
            "INSERT INTO moz_formhistory VALUES ('searchbar-history'),('email'),('name')",
        ])
        try fx.file(profile + "/logins.json", contents: Data(#"{"logins":[{"id":1},{"id":2}]}"#.utf8))
        let report = try #require(BrowserTraceBuilder(roots: fx.roots).reports().first)
        #expect(report.browser == .firefox && report.profile?.name == "main")
        let traces = Dictionary(uniqueKeysWithValues: report.traces.map { ($0.id, $0) })

        let places = try #require(traces["firefox/p.main/history"])
        #expect(!places.removable && !places.canSelect && places.countText == "2 visits · 1 download")
        #expect(places.note?.contains("bookmarks") == true)

        let forms = try #require(traces["firefox/p.main/forms"])
        #expect(forms.kinds == [.autofill, .searchQueries] && forms.canSelect)
        #expect(forms.countText == "2 form entries · 1 search")

        #expect(traces["firefox/p.main/cookies"]?.countText == "0 items")
        #expect(traces["firefox/p.main/passwords"]?.countText == "2 saved passwords")
        #expect(traces["firefox/p.main/passwords"]?.canSelect == false)
    }

    @Test func safariNeedsFullDiskAccessWhenLocked() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Safari/History.db")
        fx.lock(fx.resolve("~/Library/Safari"))
        let report = try #require(BrowserTraceBuilder(roots: fx.roots).reports().first)
        #expect(report.browser == .safari && report.needsFullDiskAccess && report.traces.isEmpty)
    }

    @Test func safariTracesFromFixture() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("/Applications/Safari.app")
        try FixtureDB.create(fx.resolve("~/Library/Safari/History.db"), [
            "CREATE TABLE history_items(id INTEGER)", "INSERT INTO history_items VALUES (1),(2),(3),(4)"])
        _ = try fx.plist("~/Library/Safari/Downloads.plist", ["DownloadHistory": [["a": 1], ["b": 2]]])
        _ = try fx.plist("~/Library/Safari/LastSession.plist", ["SessionWindows": [["TabStates": [1, 2, 3]], ["TabStates": [4]]]])
        try fx.file("~/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies",
                    contents: ProtectionBrowserTests.binaryCookies(pages: [3, 2]))
        try fx.file("~/Library/Safari/LocalStorage/https_a.localstorage")
        let report = try #require(BrowserTraceBuilder(roots: fx.roots).reports().first)
        let traces = Dictionary(uniqueKeysWithValues: report.traces.map { ($0.id, $0) })
        #expect(traces["safari/history"]?.countText == "4 sites")
        #expect(traces["safari/downloads"]?.countText == "2 downloads")
        #expect(traces["safari/session"]?.countText == "4 tabs")
        #expect(traces["safari/cookies"]?.countText == "5 cookies")
        #expect(traces["safari/storage"]?.countText == "1 entry")
        let passwords = try #require(traces["safari/passwords"])
        #expect(!passwords.canSelect && passwords.itemCount == nil && passwords.files.isEmpty)
    }

    /// A minimal `Cookies.binarycookies`: header, page sizes, pages with a cookie count each.
    static func binaryCookies(pages: [Int]) -> Data {
        var data = Data("cook".utf8)
        func be(_ value: Int) { data.append(contentsOf: withUnsafeBytes(of: UInt32(value).bigEndian, Array.init)) }
        func le(_ value: Int) { data.append(contentsOf: withUnsafeBytes(of: UInt32(value).littleEndian, Array.init)) }
        be(pages.count)
        for _ in pages { be(16) }
        for count in pages { le(0x100); le(count); le(0); le(0) }
        return data
    }

    // MARK: Running browsers and removal

    @Test func runningBrowserDetection() {
        #expect(BrowserCatalog.running(in: ["com.apple.Safari", "com.apple.finder"]) == [.safari])
        #expect(BrowserCatalog.running(in: ["org.mozilla.firefoxdeveloperedition"]) == [.firefox])
        #expect(BrowserCatalog.running(in: ["com.google.Chrome.helper", "com.google.Chrome"]) == [.chrome])
        #expect(BrowserCatalog.running(in: ["com.google.Chrome.canary"]).isEmpty)
    }

    func trace(_ fx: Fixture, _ browser: BrowserID, kinds: [TraceKind] = [.cookies], removable: Bool = true,
               file: String) throws -> PrivacyTrace {
        let url = try fx.file(file, bytes: 50)
        return PrivacyTrace(id: "\(browser)/\(file)", browser: browser, kinds: kinds, title: "t",
                            files: [TrashRequest(url: url, allowedRoot: url.deletingLastPathComponent())],
                            bytes: 50, itemCount: 1, countText: "1", note: nil, removable: removable)
    }

    @Test func planHoldsBackRunningBrowsersAndNeverIncludesPasswords() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let chrome = try trace(fx, .chrome, file: "~/c/Cookies")
        let firefox = try trace(fx, .firefox, file: "~/f/cookies.sqlite")
        let passwords = try trace(fx, .chrome, kinds: [.passwords], removable: false, file: "~/c/Login Data")
        let sneaky = PrivacyTrace(id: "x", browser: .chrome, kinds: [.passwords], title: "", files: passwords.files,
                                  bytes: 1, itemCount: 1, countText: "", note: nil, removable: true)
        let plan = PrivacyCleaner.plan(traces: [chrome, firefox, passwords, sneaky], recent: [],
                                       runningBundleIDs: ["com.google.Chrome"])
        #expect(plan.traces.map(\.id) == [firefox.id])
        #expect(plan.blocked[.chrome]?.map(\.id) == [chrome.id])
        #expect(!plan.requests.contains { $0.url.lastPathComponent == "Login Data" })

        let skipped = PrivacyCleaner.plan(traces: [chrome, firefox], recent: [], runningBundleIDs: ["com.google.Chrome"],
                                          skipping: [.chrome])
        #expect(skipped.traces.map(\.id) == [firefox.id] && skipped.blocked.isEmpty)
    }
}

/// Moves fixture files to the real Trash and puts them back.
@Suite("Protection · privacy removal", .serialized)
struct ProtectionRemovalTests {
    @Test func removalRechecksRunningBrowsersAndUndoes() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let trash = TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                                 ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")))
        let tests = ProtectionBrowserTests()
        let chrome = try tests.trace(fx, .chrome, file: "~/Library/Application Support/Google/Chrome/Default/Cookies")
        let firefox = try tests.trace(fx, .firefox, file: "~/Library/Application Support/Firefox/Profiles/p/cookies.sqlite")
        let plan = PrivacyCleaner.plan(traces: [chrome, firefox], recent: [], runningBundleIDs: [])
        #expect(plan.count == 2)
        // Chrome was opened after the confirmation sheet: its files must stay put.
        let (outcome, blocked) = PrivacyCleaner.moveToTrash(plan, trash: trash, confirmed: UserConfirmation(),
                                                            runningBundleIDs: ["com.google.Chrome"])
        #expect(outcome.moved.count == 1 && blocked[.chrome]?.count == 1)
        #expect(FileManager.default.fileExists(atPath: chrome.files[0].url.path))
        #expect(!FileManager.default.fileExists(atPath: firefox.files[0].url.path))
        #expect(trash.undo(batch: outcome.batch).restored.count == 1)
        #expect(FileManager.default.fileExists(atPath: firefox.files[0].url.path))
    }

    @Test func symlinkedTraceOutsideItsFolderIsRefused() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let trash = TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                                 ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")))
        let precious = try fx.file("~/Documents/precious.txt")
        let link = try fx.symlink("~/Library/Safari/History.db", to: precious.path)
        let trace = PrivacyTrace(id: "safari/history", browser: .safari, kinds: [.history], title: "History",
                                 files: [TrashRequest(url: link, allowedRoot: fx.resolve("~/Library/Safari"))],
                                 bytes: 1, itemCount: 1, countText: "1", note: nil, removable: true)
        let (outcome, _) = PrivacyCleaner.moveToTrash(PrivacyCleaner.plan(traces: [trace], recent: [], runningBundleIDs: []),
                                                      trash: trash, confirmed: UserConfirmation(), runningBundleIDs: [])
        #expect(outcome.moved.isEmpty && outcome.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: precious.path))
    }
}
