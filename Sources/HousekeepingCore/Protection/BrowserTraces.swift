import Foundation

/// One privacy row: the files behind one or more trace kinds of one browser profile.
public struct PrivacyTrace: Identifiable, Sendable, Hashable {
    public let id: String
    public let browser: BrowserID
    public let kinds: [TraceKind]
    public let title: String
    /// The files that move to the Trash together, each with the folder it must stay inside.
    public let files: [TrashRequest]
    public let bytes: Int64
    /// nil = couldn't be counted.
    public let itemCount: Int?
    public let countText: String
    /// Shown as an info hint: shared files, what stays, what can come back.
    public let note: String?
    /// False for saved passwords (list-only by design) and files that hold things you'd keep.
    public let removable: Bool

    public var isEmpty: Bool { files.isEmpty || itemCount == 0 }
    public var canSelect: Bool { removable && !isEmpty }
}

public struct BrowserReport: Identifiable, Sendable {
    public var id: String { "\(browser.rawValue)/\(profile?.folder.lastPathComponent ?? "-")" }
    public let browser: BrowserID
    public let profile: BrowserProfile?
    public var traces: [PrivacyTrace]
    public var needsFullDiskAccess = false

    public var name: String { BrowserCatalog.info(browser).name }
}

/// Builds the trace rows for each browser. Read-only: lists, measures and counts.
struct BrowserTraceBuilder {
    let roots: Roots

    func reports() -> [BrowserReport] {
        BrowserCatalog.all.filter { BrowserCatalog.isPresent($0, roots: roots) }.flatMap { info -> [BrowserReport] in
            switch info.id {
            case .safari: [safari()]
            case .chrome: BrowserProfiles.chrome(roots.home(info.dataFolder)).map(chrome)
            case .firefox: BrowserProfiles.firefox(roots.home(info.dataFolder), roots: roots).map(firefox)
            }
        }
    }

    // MARK: Safari

    func safari() -> BrowserReport {
        let base = roots.home(BrowserCatalog.safari.dataFolder)
        let container = roots.home("Library/Containers/com.apple.Safari/Data/Library")
        if case .failure(let error) = DirectoryListing.list(base), error.code == .EPERM || error.code == .EACCES {
            return BrowserReport(browser: .safari, profile: nil, traces: [], needsFullDiskAccess: true)
        }
        let history = base.appendingPathComponent("History.db")
        let cookies = container.appendingPathComponent("Cookies/Cookies.binarycookies")
        let storage = [base.appendingPathComponent("LocalStorage"), base.appendingPathComponent("Databases"),
                       container.appendingPathComponent("WebKit/WebsiteData/LocalStorage"),
                       container.appendingPathComponent("WebKit/WebsiteData/IndexedDB"),
                       container.appendingPathComponent("WebKit/WebsiteData/Default")].filter(exists)
        let downloads = base.appendingPathComponent("Downloads.plist")
        let session = base.appendingPathComponent("LastSession.plist")
        let historyCount = SQLiteReader.count(history, "SELECT COUNT(*) FROM history_items")
        let traces = [
            trace(.safari, "history", [.history], "History", sqliteFamily(history, root: base), count: historyCount,
                  unit: ("site", nil), note: "If Safari syncs through iCloud, your other devices may sync history back."),
            trace(.safari, "cookies", [.cookies], "Cookies", existing([cookies], root: cookies.deletingLastPathComponent()),
                  count: PrivacyCounters.binaryCookies(cookies), unit: ("cookie", nil),
                  note: "You'll be signed out of websites."),
            trace(.safari, "storage", [.localStorage], "Website data",
                  storage.map { TrashRequest(url: $0, allowedRoot: $0.deletingLastPathComponent()) },
                  count: storage.isEmpty ? 0 : PrivacyCounters.children(storage), unit: ("entry", "entries"),
                  note: "Local storage and databases that websites keep on this Mac."),
            trace(.safari, "downloads", [.downloads], "Downloads list", existing([downloads], root: base),
                  count: PrivacyCounters.plistArray(downloads, key: "DownloadHistory"), unit: ("download", nil),
                  note: "Only the list in Safari. The downloaded files stay where they are."),
            trace(.safari, "session", [.sessionTabs], "Last-session tabs", existing([session], root: base),
                  count: PrivacyCounters.safariSessionTabs(session), unit: ("tab", nil),
                  note: "Safari can't reopen the windows from your last session afterwards."),
            passwords(.safari, "passwords", files: [], count: nil, text: "Kept in the Passwords app",
                      note: "Safari's passwords live in your keychain. HouseKeeper never reads or removes them; manage them in the Passwords app."),
        ]
        return BrowserReport(browser: .safari, profile: nil, traces: traces)
    }

    // MARK: Chrome

    func chrome(_ profile: BrowserProfile) -> BrowserReport {
        let base = profile.folder
        let key = "chrome/\(base.lastPathComponent)"
        let history = base.appendingPathComponent("History")
        let historyFiles = sqliteFamily(history, root: base) + existing([base.appendingPathComponent("Visited Links")], root: base)
        let historyCount = combined([
            (SQLiteReader.count(history, "SELECT COUNT(*) FROM urls"), "site", nil),
            (SQLiteReader.count(history, "SELECT COUNT(*) FROM downloads"), "download", nil),
            (SQLiteReader.count(history, "SELECT COUNT(*) FROM keyword_search_terms"), "search", "searches"),
        ], hasFiles: !historyFiles.isEmpty)
        let cookieDB = [base.appendingPathComponent("Network/Cookies"), base.appendingPathComponent("Cookies")]
        let cookieFiles = sqliteFamily(cookieDB[0], root: base) + sqliteFamily(cookieDB[1], root: base)
        let cookieCount = cookieDB.compactMap { SQLiteReader.count($0, "SELECT COUNT(*) FROM cookies") }
        let webData = base.appendingPathComponent("Web Data")
        let sessions = existing([base.appendingPathComponent("Sessions")] + ["Current Session", "Current Tabs", "Last Session", "Last Tabs"]
            .map { base.appendingPathComponent($0) }, root: base)
        let sessionCount = sessions.reduce(0) { $0 + (PathUtils.isDirectory($1.url.path) ? PrivacyCounters.children([$1.url]) : 1) }
        let logins = ["Login Data", "Login Data For Account"].map { base.appendingPathComponent($0) }
        let loginCounts = logins.compactMap { SQLiteReader.count($0, "SELECT COUNT(*) FROM logins") }

        let traces = [
            PrivacyTrace(id: "\(key)/history", browser: .chrome, kinds: [.history, .downloads, .searchQueries],
                         title: "History, downloads & searches", files: historyFiles, bytes: size(historyFiles),
                         itemCount: historyCount.count, countText: historyCount.text,
                         note: "Chrome keeps your history, the downloads list and search queries in one database, so they're removed together. Downloaded files stay where they are.",
                         removable: true),
            trace(.chrome, "\(key)/cookies", [.cookies], "Cookies", cookieFiles,
                  count: cookieCount.isEmpty ? nil : cookieCount.reduce(0, +), unit: ("cookie", nil),
                  note: "You'll be signed out of websites."),
            trace(.chrome, "\(key)/autofill", [.autofill], "Autofill", sqliteFamily(webData, root: base),
                  count: SQLiteReader.count(webData, "SELECT COUNT(*) FROM autofill"), unit: ("entry", "entries"),
                  note: "The same file also holds saved addresses, payment cards and your search-engine list, so they're removed with it."),
            trace(.chrome, "\(key)/session", [.sessionTabs], "Last-session tabs", sessions,
                  count: sessions.isEmpty ? 0 : sessionCount, unit: ("session file", nil),
                  note: "Chrome can't restore your last session's tabs afterwards."),
            passwords(.chrome, "\(key)/passwords", files: logins.filter(exists),
                      count: loginCounts.isEmpty ? nil : loginCounts.reduce(0, +), text: nil,
                      note: "Listed only. HouseKeeper never removes saved passwords; manage them in Chrome's Password Manager."),
        ]
        return BrowserReport(browser: .chrome, profile: profile, traces: traces)
    }

    // MARK: Firefox

    func firefox(_ profile: BrowserProfile) -> BrowserReport {
        let base = profile.folder
        let key = "firefox/\(base.lastPathComponent)"
        let places = base.appendingPathComponent("places.sqlite")
        let placesFiles = sqliteFamily(places, root: base)
        let placesCount = combined([
            (SQLiteReader.count(places, "SELECT COUNT(*) FROM moz_historyvisits"), "visit", nil),
            (SQLiteReader.count(places, """
                SELECT COUNT(*) FROM moz_annos a JOIN moz_anno_attributes n ON a.anno_attribute_id = n.id \
                WHERE n.name = 'downloads/destinationFileURI'
                """), "download", nil),
        ], hasFiles: !placesFiles.isEmpty)
        let cookies = base.appendingPathComponent("cookies.sqlite")
        let forms = base.appendingPathComponent("formhistory.sqlite")
        let formFiles = sqliteFamily(forms, root: base)
        let formCount = combined([
            (SQLiteReader.count(forms, "SELECT COUNT(*) FROM moz_formhistory WHERE fieldname <> 'searchbar-history'"),
             "form entry", "form entries"),
            (SQLiteReader.count(forms, "SELECT COUNT(*) FROM moz_formhistory WHERE fieldname = 'searchbar-history'"),
             "search", "searches"),
        ], hasFiles: !formFiles.isEmpty)
        let session = existing([base.appendingPathComponent("sessionstore.jsonlz4"),
                                base.appendingPathComponent("sessionstore-backups")], root: base)
        let logins = base.appendingPathComponent("logins.json")
        let traces = [
            PrivacyTrace(id: "\(key)/history", browser: .firefox, kinds: [.history, .downloads],
                         title: "History & downloads list", files: placesFiles, bytes: size(placesFiles),
                         itemCount: placesCount.count, countText: placesCount.text,
                         note: "Firefox keeps history, the downloads list and your bookmarks in one database. Removing it would take your bookmarks too, so HouseKeeper lists it only. Use Clear Recent History in Firefox instead.",
                         removable: false),
            trace(.firefox, "\(key)/cookies", [.cookies], "Cookies", sqliteFamily(cookies, root: base),
                  count: SQLiteReader.count(cookies, "SELECT COUNT(*) FROM moz_cookies"), unit: ("cookie", nil),
                  note: "You'll be signed out of websites."),
            PrivacyTrace(id: "\(key)/forms", browser: .firefox, kinds: [.autofill, .searchQueries],
                         title: "Autofill & search queries", files: formFiles, bytes: size(formFiles),
                         itemCount: formCount.count, countText: formCount.text,
                         note: "Firefox keeps form entries and search-bar queries in one file, so they're removed together.",
                         removable: true),
            trace(.firefox, "\(key)/session", [.sessionTabs], "Last-session tabs", session,
                  count: session.isEmpty ? 0 : session.count, unit: ("session file", nil),
                  note: "Firefox can't restore your last session's tabs afterwards."),
            passwords(.firefox, "\(key)/passwords", files: [logins].filter(exists),
                      count: PrivacyCounters.firefoxLogins(logins), text: nil,
                      note: "Listed only. HouseKeeper never removes saved passwords; manage them in Firefox › Settings › Passwords."),
        ]
        return BrowserReport(browser: .firefox, profile: profile, traces: traces)
    }

    // MARK: Helpers

    private func trace(_ browser: BrowserID, _ id: String, _ kinds: [TraceKind], _ title: String, _ files: [TrashRequest],
                       count: Int?, unit: (String, String?), note: String?) -> PrivacyTrace {
        let itemCount = files.isEmpty ? 0 : count
        let text = itemCount.map { $0 == 0 ? "0 items" : PrivacyCounters.phrase($0, unit.0, unit.1) } ?? "Couldn't be counted"
        return PrivacyTrace(id: id.contains("/") ? id : "\(browser.rawValue)/\(id)", browser: browser, kinds: kinds,
                            title: title, files: files, bytes: size(files), itemCount: itemCount, countText: text,
                            note: note, removable: true)
    }

    /// Several counts kept in one file → one total and "3 sites · 1 download"; "0 items" when empty.
    private func combined(_ parts: [(Int?, String, String?)], hasFiles: Bool) -> (count: Int?, text: String) {
        guard hasFiles else { return (0, "0 items") }
        let known = parts.compactMap { part in part.0.map { (count: $0, singular: part.1, plural: part.2) } }
        guard !known.isEmpty else { return (nil, "Couldn't be counted") }
        let total = known.reduce(0) { $0 + $1.count }
        if total == 0 { return (0, "0 items") }
        return (total, known.map { PrivacyCounters.phrase($0.count, $0.singular, $0.plural) }.joined(separator: " · "))
    }

    /// Saved passwords: always list-only, never removable, never selectable.
    private func passwords(_ browser: BrowserID, _ id: String, files: [URL], count: Int?, text: String?, note: String) -> PrivacyTrace {
        let countText = text ?? count.map { PrivacyCounters.phrase($0, "saved password") } ?? (files.isEmpty ? "0 items" : "Couldn't be counted")
        return PrivacyTrace(id: id.contains("/") ? id : "\(browser.rawValue)/\(id)", browser: browser, kinds: [.passwords],
                            title: "Saved passwords", files: [], bytes: 0,
                            itemCount: text == nil ? (files.isEmpty ? 0 : count) : nil,
                            countText: countText, note: note, removable: false)
    }

    /// A SQLite database and its side files, whichever exist. They must always move together.
    func sqliteFamily(_ db: URL, root: URL) -> [TrashRequest] {
        existing(["", "-wal", "-shm", "-journal"].map { URL(fileURLWithPath: db.path + $0) }, root: root)
    }

    func existing(_ urls: [URL], root: URL) -> [TrashRequest] {
        urls.filter(exists).map { TrashRequest(url: $0, allowedRoot: root) }
    }

    func exists(_ url: URL) -> Bool { PathUtils.lstatError(url.path) == 0 }

    func size(_ files: [TrashRequest]) -> Int64 {
        FileWalker().measure(files.map(\.url)).reduce(0) { $0 + $1.allocated }
    }
}
