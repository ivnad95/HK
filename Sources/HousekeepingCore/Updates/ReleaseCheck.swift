import Foundation

/// The running copy of Housekeeper (`CFBundleShortVersionString` / `CFBundleVersion`).
public struct InstalledVersion: Equatable, Sendable {
    public let version: String
    public let build: String?

    public init(version: String, build: String?) {
        self.version = version
        self.build = build
    }

    /// Nil when there's no version (e.g. `swift run` without an app bundle).
    public static func from(infoDictionary info: [String: Any]?) -> InstalledVersion? {
        guard let version = (info?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespaces), !version.isEmpty else { return nil }
        let build = (info?["CFBundleVersion"] as? String)?.trimmingCharacters(in: .whitespaces)
        return InstalledVersion(version: version, build: build?.isEmpty == false ? build : nil)
    }

    public var display: String { build.map { "\(version) (\($0))" } ?? version }
}

/// A macOS version as numbers, so it's easy to compare and to fake in tests.
public struct SystemVersion: Equatable, Sendable, CustomStringConvertible {
    public let major: Int, minor: Int, patch: Int

    public init(_ major: Int, _ minor: Int = 0, _ patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public static var current: SystemVersion {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return SystemVersion(v.majorVersion, v.minorVersion, v.patchVersion)
    }

    public var description: String { patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)" }

    /// True when this system is at least `minimum` ("14", "14.2", "14.2.1").
    public func satisfies(_ minimum: String) -> Bool {
        let parts = minimum.split(separator: ".").map { Int($0) ?? 0 } + [0, 0, 0]
        return (major, minor, patch) >= (parts[0], parts[1], parts[2])
    }
}

public enum ReleaseVerdict: Equatable, Sendable {
    case upToDate(latest: ReleaseInfo)
    case available(ReleaseInfo)
    /// Newer, but this Mac's macOS is too old for it, so no Download button is offered.
    case needsNewerSystem(ReleaseInfo, required: String)

    /// The release the feed announced, whatever the verdict.
    public var release: ReleaseInfo {
        switch self {
        case .upToDate(let latest): latest
        case .available(let release), .needsNewerSystem(let release, _): release
        }
    }

    public static func judge(_ latest: ReleaseInfo, installed: InstalledVersion, system: SystemVersion) -> ReleaseVerdict {
        guard isNewer(latest, than: installed) else { return .upToDate(latest: latest) }
        if let minimum = latest.minimumSystem, !system.satisfies(minimum) {
            return .needsNewerSystem(latest, required: minimum)
        }
        return .available(latest)
    }

    /// A higher version wins; with the same version, a higher build wins.
    public static func isNewer(_ latest: ReleaseInfo, than installed: InstalledVersion) -> Bool {
        switch VersionComparator.compare(latest.version, installed.version) {
        case .orderedDescending: return true
        case .orderedAscending: return false
        case .orderedSame:
            guard let new = latest.build, let current = installed.build else { return false }
            return VersionComparator.isNewer(new, than: current)
        }
    }
}

/// "At most daily": automatic checks only when switched on and a day has passed since the last one.
public enum ReleaseCheckSchedule {
    public static let interval: TimeInterval = 24 * 60 * 60

    public static func isDue(autoCheck: Bool, lastCheck: Date?, now: Date = Date()) -> Bool {
        guard autoCheck else { return false }
        guard let lastCheck else { return true }
        // A last check well in the future means the clock was turned back; don't wait for it to catch up.
        if lastCheck > now.addingTimeInterval(60 * 60) { return true }
        return now.timeIntervalSince(lastCheck) >= interval
    }

    /// When the next automatic check may run; nil when automatic checks are off.
    public static func nextCheck(autoCheck: Bool, lastCheck: Date?, now: Date = Date()) -> Date? {
        guard autoCheck else { return nil }
        guard let lastCheck, !isDue(autoCheck: true, lastCheck: lastCheck, now: now) else { return now }
        return lastCheck.addingTimeInterval(interval)
    }
}

public enum ReleaseCheckResult: Equatable, Sendable {
    case notConfigured
    case verdict(ReleaseVerdict)
    case failed(String)
}

/// One update check: fetch the feed, validate it, compare with the running version. Never downloads the
/// release itself.
public struct ReleaseChecker: Sendable {
    public let fetcher: ReleaseFeedFetcher

    public init(fetcher: ReleaseFeedFetcher) {
        self.fetcher = fetcher
    }

    public func check(_ location: ReleaseFeedLocation, installed: InstalledVersion?,
                      system: SystemVersion = .current) async -> ReleaseCheckResult {
        if case .notConfigured = location { return .notConfigured }
        guard let installed else {
            return .failed("This copy of HouseKeeper has no version number, so it can't be compared.")
        }
        do {
            let data = try await fetcher.fetch(location)
            let latest: ReleaseInfo
            let verdict: ReleaseVerdict
            if location == .remote(FreeGitHubReleaseFeed.endpoint) {
                latest = try FreeGitHubReleaseFeed.parse(data)
                guard let compared = FreeGitHubReleaseFeed.judge(latest, installed: installed, system: system) else {
                    return .failed("This copy has no valid Free build number, so releases can't be compared.")
                }
                verdict = compared
            } else {
                latest = try parse(data)
                verdict = ReleaseVerdict.judge(latest, installed: installed, system: system)
            }
            coreLog.notice("update check: feed offers \(latest.version, privacy: .public), running \(installed.display, privacy: .public)")
            return .verdict(verdict)
        } catch {
            let reason = String(describing: error)
            coreLog.error("update check failed: \(reason, privacy: .public)")
            return .failed(reason)
        }
    }

    private func parse(_ data: Data) throws(ReleaseFetchError) -> ReleaseInfo {
        do {
            return try ReleaseFeed.parse(data)
        } catch {
            throw .refused(error.description)
        }
    }
}
