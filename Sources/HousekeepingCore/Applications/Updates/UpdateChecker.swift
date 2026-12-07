import Foundation

/// An available update. Housekeeper only links out; it never downloads or installs.
public struct AppUpdate: Identifiable, Sendable {
    public enum Source: String, Sendable { case sparkle = "Developer feed", appStore = "App Store", homebrew = "Homebrew" }

    public var id: String { "\(source.rawValue):\(appPath ?? name)" }
    public let name: String
    /// Nil for a Homebrew cask that doesn't match a listed app.
    public let appPath: String?
    public let bundleID: String?
    public let source: Source
    public let currentVersion: String?
    public let newVersion: String?
    public let date: Date?
    public let size: Int64?
    public let notes: String?
    /// Where "Get Update" goes: the product page, else the download in the browser.
    public let link: URL?
    public let releaseNotesLink: URL?
}

public struct UpdateFailure: Identifiable, Sendable, Error {
    public var id: String { name }
    public let name: String
    public let reason: String
}

public struct UpdateReport: Sendable {
    public var updates: [AppUpdate] = []
    /// Apps whose feed was read and that are current.
    public var upToDate: [String] = []
    public var failures: [UpdateFailure] = []
    /// App Store apps: their updates are in the App Store (link out).
    public var appStoreApps: [AppRecord] = []
    /// Nil when brew isn't installed; otherwise how many casks were outdated, or the error.
    public var homebrew: Result<Int, UpdateFailure>?
    public var checkedAt = Date()
}

/// Checks Sparkle feeds and Homebrew casks. Runs only when the user clicks "Check for Updates".
public struct UpdateChecker: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    public let roots: Roots
    public let runner: (any CommandRunning)?
    public let fetch: Fetch
    public var maxConcurrentFeeds = 6

    public init(roots: Roots, runner: (any CommandRunning)?, fetch: Fetch? = nil) {
        self.roots = roots
        self.runner = runner
        self.fetch = fetch ?? Self.webFetch(roots: roots)
    }

    public func check(_ apps: [AppRecord], progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil) async -> UpdateReport {
        var report = UpdateReport()
        report.appStoreApps = apps.filter(\.isAppStore)
        let feeds = apps.filter { !$0.isAppStore && $0.sparkleFeed != nil }
        let fetch = fetch
        await withTaskGroup(of: (AppRecord, Result<AppcastItem?, UpdateFailure>).self) { group in
            var next = 0
            var done = 0
            func addNext() {
                guard next < feeds.count else { return }
                let app = feeds[next]
                next += 1
                group.addTask { (app, await Self.checkFeed(app, fetch: fetch)) }
            }
            for _ in 0..<min(maxConcurrentFeeds, feeds.count) { addNext() }
            for await (app, result) in group {
                done += 1
                progress?(done, feeds.count)
                switch result {
                case .success(let item?): report.updates.append(Self.update(app, item))
                case .success(nil): report.upToDate.append(app.name)
                case .failure(let failure): report.failures.append(failure)
                }
                addNext()
            }
        }
        if let runner, let brew = Homebrew.executable(roots) {
            switch await Homebrew.outdatedCasks(brew: brew, runner: runner) {
            case .success(let casks):
                report.homebrew = .success(casks.count)
                let alreadyListed = Set(report.updates.compactMap(\.appPath))
                var matchedTokens = Set<String>()
                for app in apps where !app.isAppStore {
                    guard let cask = Homebrew.cask(for: app, in: casks), matchedTokens.insert(cask.token).inserted else { continue }
                    if alreadyListed.contains(app.url.path) { continue }
                    report.updates.append(Self.update(cask, app: app))
                }
                for cask in casks where !matchedTokens.contains(cask.token) {
                    report.updates.append(Self.update(cask, app: nil))
                }
            case .failure(let failure):
                report.homebrew = .failure(failure)
            }
        }
        report.updates.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        report.failures.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        report.checkedAt = Date()
        return report
    }

    /// The newest eligible release if it's newer than the installed one; nil if up to date.
    static func checkFeed(_ app: AppRecord, fetch: Fetch) async -> Result<AppcastItem?, UpdateFailure> {
        guard let feed = app.sparkleFeed else { return .success(nil) }
        do {
            let items = try Appcast.parse(try await fetch(feed))
            guard let newest = Appcast.newest(items) else {
                return .failure(UpdateFailure(name: app.name, reason: "The feed lists no release for this Mac."))
            }
            return .success(Appcast.isUpdate(newest, build: app.build, version: app.version) ? newest : nil)
        } catch let error as AppcastError {
            return .failure(UpdateFailure(name: app.name, reason: error.description))
        } catch {
            return .failure(UpdateFailure(name: app.name, reason: error.localizedDescription))
        }
    }

    static func update(_ app: AppRecord, _ item: AppcastItem) -> AppUpdate {
        AppUpdate(name: app.name, appPath: app.url.path, bundleID: app.bundleID, source: .sparkle,
                  currentVersion: app.version ?? app.build, newVersion: item.displayVersion, date: item.date,
                  size: item.length, notes: item.notes, link: item.infoURL ?? item.releaseNotesURL ?? item.downloadURL,
                  releaseNotesLink: item.releaseNotesURL)
    }

    static func update(_ cask: HomebrewCask, app: AppRecord?) -> AppUpdate {
        AppUpdate(name: app?.name ?? cask.token, appPath: app?.url.path, bundleID: app?.bundleID, source: .homebrew,
                  currentVersion: cask.installedVersion, newVersion: cask.currentVersion, date: nil, size: nil,
                  notes: "Update it with Homebrew: brew upgrade --cask \(cask.token)", link: cask.pageURL,
                  releaseNotesLink: nil)
    }

    public enum FetchError: Error, LocalizedError {
        case refused(String)
        case http(Int)
        case tooLarge

        public var errorDescription: String? {
            switch self {
            case .refused(let reason): reason
            case .http(let status): "The feed answered with HTTP status \(status)."
            case .tooLarge: "The feed is unexpectedly large."
            }
        }
    }

    /// HTTP(S) GET of a feed. In development builds, `file:` URLs work inside a development root (HK_ROOT), so
    /// fixtures can be checked offline; nothing else is ever read.
    public static func webFetch(roots: Roots) -> Fetch {
        { url in
            let scheme = url.scheme?.lowercased() ?? ""
#if HOUSEKEEPER_DEV
            if scheme == "file" {
                let path = PathUtils.realPath(url.path) ?? url.path
                guard roots.isOverridden, PathUtils.isInside(path, PathUtils.realPath(roots.root.path) ?? roots.root.path) else {
                    throw FetchError.refused("Local feed files are only read in development.")
                }
                return try Data(contentsOf: URL(fileURLWithPath: path))
            }
#endif
            guard scheme == "https" || scheme == "http" else { throw FetchError.refused("Unsupported feed address.") }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.httpMethod = "GET"
            request.setValue("HouseKeeper update check", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw FetchError.http(http.statusCode) }
            guard data.count < 8_000_000 else { throw FetchError.tooLarge }
            return data
        }
    }
}
