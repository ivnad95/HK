import AppKit
import HousekeepingCore
import os

/// Manual updates for the public Free preview channel. No Sparkle install path is enabled in Free.
@MainActor @Observable
final class ReleaseUpdatesModel {
    enum Status: Equatable {
        case notConfigured
        case misconfigured(String)
        /// Configured, not checked yet.
        case idle
        case checking
        case upToDate(latest: String)
        case available(ReleaseInfo)
        case needsNewerSystem(ReleaseInfo, required: String)
        case failed(String)
    }

    let location: ReleaseFeedLocation
    let installed: InstalledVersion?
    let system: SystemVersion
    private(set) var status: Status
    private(set) var autoCheck = false
    private(set) var lastCheck: Date?
    /// True while the running check was started by the daily schedule rather than a click.
    private(set) var checkIsAutomatic = false

    @ObservationIgnored private weak var host: AppModel?
    @ObservationIgnored private let checker: ReleaseChecker
    @ObservationIgnored private let store: ReleaseCheckStore
    @ObservationIgnored private var notifyingBuild: Int?
    private enum Preference {
        static let optIn = "HouseKeeper.Free.notifyAboutUpdates.v1"
        static let lastCheck = "HouseKeeper.Free.lastUpdateCheck.v1"
        static let lastNotified = "HouseKeeper.Free.lastNotifiedBuild.v1"
    }
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?
#if HOUSEKEEPER_DEV
    /// Development builds only (HK_ROOT set): `HK_UPDATE_AUTOPILOT=check` runs one check at launch for screenshots.
    @ObservationIgnored let screenshotStep: String?
#endif
    nonisolated private static let log = Logger(subsystem: "app.housekeeping", category: "updates")

    init(roots: Roots, host: AppModel, bundle: Bundle = .main) {
        self.host = host
        let version = InstalledVersion.from(infoDictionary: bundle.infoDictionary)
        installed = version
        let publicLocation: ReleaseFeedLocation = version == nil ? .notConfigured : .remote(FreeGitHubReleaseFeed.endpoint)
#if HOUSEKEEPER_DEV
        let fixture = ReleaseFeedLocation.resolve(infoValue: nil, roots: roots)
        if case .local = fixture { location = fixture } else { location = publicLocation }
#else
        location = publicLocation
#endif
        system = .current
        checker = ReleaseChecker(fetcher: ReleaseFeedFetcher(roots: roots))
        store = ReleaseCheckStore(fileURL: roots.appData.appendingPathComponent("free-update-check-v1.json"))
#if HOUSEKEEPER_DEV
        screenshotStep = roots.isOverridden ? ProcessInfo.processInfo.environment["HK_UPDATE_AUTOPILOT"] : nil
#endif
        status = .notConfigured
        autoCheck = UserDefaults.standard.bool(forKey: Preference.optIn)
        lastCheck = UserDefaults.standard.object(forKey: Preference.lastCheck) as? Date
        status = initialStatus()
        if case .invalid(let reason) = location {
            Self.log.error("update feed address rejected: \(reason, privacy: .public)")
        }
    }

    var isConfigured: Bool {
        switch location {
        case .notConfigured, .invalid: false
        default: true // .remote (and .local in development builds)
        }
    }

    var isChecking: Bool { status == .checking }
    var canCheckNow: Bool { isConfigured }
    var storageError: String? { store.lastError }
    var notificationPermissionDenied: Bool { host?.companion?.notifications.authorization == .denied }
    func openNotificationSettings() { host?.companion?.notifications.openSystemSettings() }

    /// What the Settings caption names as the source of the feed.
    var feedSource: String? {
        switch location {
        case .remote(let url): return url.host
#if HOUSEKEEPER_DEV
        case .local: return "a local test feed"
#endif
        case .notConfigured, .invalid: return nil
        }
    }

    // MARK: Checking

    /// "Check Now" (an explicit click): always runs when configured.
    func checkNow() {
        Task { await check(automatic: false) }
    }

    /// Starts the daily schedule: checks when switched on and due, re-evaluated every hour while running.
    func startSchedule() {
#if HOUSEKEEPER_DEV
        if screenshotStep == "check" { checkNow() }
#endif
        scheduleTask?.cancel()
        scheduleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3)) // let the launch settle first
            while !Task.isCancelled {
                await self?.checkIfDue()
                try? await Task.sleep(for: .seconds(60 * 60))
            }
        }
    }

    func setAutoCheck(_ on: Bool) {
        autoCheck = on
        UserDefaults.standard.set(on, forKey: Preference.optIn)
        Self.log.notice("automatic update checks \(on ? "on" : "off", privacy: .public)")
        if on {
            Task {
                await host?.companion?.notifications.requestIfNeeded()
                if case .available(let release) = status { await notifyIfNeeded(release) }
                await checkIfDue()
            }
        }
    }

    func checkIfDue() async {
        guard isConfigured, ReleaseCheckSchedule.isDue(autoCheck: autoCheck, lastCheck: lastCheck) else { return }
        await check(automatic: true)
    }

    func check(automatic: Bool) async {
        guard isConfigured, !isChecking else { return }
        Self.log.notice("\(automatic ? "automatic" : "manual", privacy: .public) update check started")
        checkIsAutomatic = automatic
        status = .checking
        let result = await checker.check(location, installed: installed, system: system)
        checkIsAutomatic = false
        let now = Date()
        // Every finished attempt counts, so automatic checks stay at most daily even while offline.
        lastCheck = now
        UserDefaults.standard.set(now, forKey: Preference.lastCheck)
        switch result {
        case .notConfigured:
            status = .notConfigured
        case .failed(let reason):
            status = .failed(reason)
        case .verdict(let verdict):
            store.save(ReleaseCheckRecord(checkedAt: now, latest: verdict.release))
            status = Self.status(for: verdict)
            if case .available(let release) = verdict {
                host?.availableUpdate = release
                await notifyIfNeeded(release)
            } else {
                host?.availableUpdate = nil
            }
        }
    }

    // MARK: Link out

    /// Opens the release's download page in the browser (an explicit click). HTTPS only, checked again here.
    func openDownload(_ release: ReleaseInfo) {
        guard FreeGitHubReleaseFeed.permitsDetailsURL(release.downloadURL) else {
            Self.log.error("download link refused: outside the public HouseKeeper Free preview channel")
            return
        }
        Self.log.notice("opening the download page for \(release.version, privacy: .public)")
        NSWorkspace.shared.open(release.downloadURL)
    }

    // MARK: Helpers

    private func initialStatus() -> Status {
        switch location {
        case .notConfigured: return .notConfigured
        case .invalid(let reason): return .misconfigured(reason)
        default: break // configured
        }
        return .idle // the last check's record arrives with `adoptCachedRecord()`, after first paint (M26)
    }

    /// Reads the record of the last check off the main thread and shows its verdict, unless a check has run since
    /// or the feed isn't configured. `free-update-check-v1.json` is not decoded before the first window is on screen (M26).
    func adoptCachedRecord() async {
        guard location == .remote(FreeGitHubReleaseFeed.endpoint), status == .idle, let installed else { return }
        let store = store
        let record = await Task.detached(priority: .utility) { store.preload(); return store.record }.value
        guard status == .idle, let record,
              let verdict = FreeGitHubReleaseFeed.judge(record.latest, installed: installed, system: system) else { return }
        status = Self.status(for: verdict)
        if case .available(let release) = verdict {
            host?.availableUpdate = release
        }
    }

    private func notifyIfNeeded(_ release: ReleaseInfo) async {
        guard location == .remote(FreeGitHubReleaseFeed.endpoint), autoCheck,
              FreeGitHubReleaseFeed.permitsDetailsURL(release.downloadURL),
              let build = FreeGitHubReleaseFeed.buildNumber(release.build),
              build > UserDefaults.standard.integer(forKey: Preference.lastNotified), notifyingBuild == nil,
              let notifications = host?.companion?.notifications else { return }
        notifyingBuild = build
        defer { notifyingBuild = nil }
        await notifications.refreshAuthorization()
        guard autoCheck else { return }
        if await notifications.postFreeUpdateNotification(version: release.version, build: build) {
            UserDefaults.standard.set(build, forKey: Preference.lastNotified)
        }
    }

    private static func status(for verdict: ReleaseVerdict) -> Status {
        switch verdict {
        case .upToDate(let latest): .upToDate(latest: latest.version)
        case .available(let release): .available(release)
        case .needsNewerSystem(let release, let required): .needsNewerSystem(release, required: required)
        }
    }
}
