import AppKit
import HousekeepingCore
import os

/// Update checks for Housekeeper itself (SPEC §2.9 "auto-update", default #5). Link out only: a check reads
/// the JSON feed named by `HKUpdateFeedURL`, and "Download" opens the release page in the browser. Nothing is
/// ever downloaded or installed by the app.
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
    /// True while the running check was started by the daily schedule rather than a click.
    private(set) var checkIsAutomatic = false

    @ObservationIgnored private weak var host: AppModel?
    @ObservationIgnored private let checker: ReleaseChecker
    @ObservationIgnored private let store: ReleaseCheckStore
    let sparkle: SparkleUpdateController?
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?
#if HOUSEKEEPER_DEV
    /// Development builds only (HK_ROOT set): `HK_UPDATE_AUTOPILOT=check` runs one check at launch for screenshots.
    @ObservationIgnored let screenshotStep: String?
#endif
    nonisolated private static let log = Logger(subsystem: "app.housekeeping", category: "updates")

    init(roots: Roots, host: AppModel, bundle: Bundle = .main) {
        self.host = host
        location = ReleaseFeedLocation.resolve(infoValue: bundle.object(forInfoDictionaryKey: ReleaseFeedLocation.infoKey),
                                               roots: roots)
        installed = InstalledVersion.from(infoDictionary: bundle.infoDictionary)
        system = .current
        checker = ReleaseChecker(fetcher: ReleaseFeedFetcher(roots: roots))
        store = ReleaseCheckStore(roots: roots)
#if HOUSEKEEPER_DEV
        screenshotStep = roots.isOverridden ? ProcessInfo.processInfo.environment["HK_UPDATE_AUTOPILOT"] : nil
#endif
        status = .notConfigured
        if let configuration = SparkleUpdateConfiguration(info: bundle.infoDictionary) {
            sparkle = SparkleUpdateController(configuration: configuration, automatic: host.settings.autoCheckUpdates)
        } else {
            sparkle = nil
        }
        status = initialStatus()
        if case .invalid(let reason) = location {
            Self.log.error("update feed address rejected: \(reason, privacy: .public)")
        }
    }

    var isConfigured: Bool {
        switch location {
        case .notConfigured, .invalid: sparkle != nil
        default: true // .remote (and .local in development builds)
        }
    }

    var isChecking: Bool { status == .checking }
    var canCheckNow: Bool { sparkle?.canCheckForUpdates ?? isConfigured }
    var lastCheck: Date? { sparkle?.lastUpdateCheck ?? host?.settings.lastUpdateCheck }
    var autoCheck: Bool { host?.settings.autoCheckUpdates ?? false }
    var storageError: String? { store.lastError }

    /// What the Settings caption names as the source of the feed.
    var feedSource: String? {
        if let sparkle { return sparkle.feedHost }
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
        if let sparkle { sparkle.checkNow() } else { Task { await check(automatic: false) } }
    }

    /// Starts the daily schedule: checks when switched on and due, re-evaluated every hour while running.
    func startSchedule() {
        if let sparkle {
            sparkle.start()
            return
        }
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
        host?.updateSettings { $0.autoCheckUpdates = on }
        Self.log.notice("automatic update checks \(on ? "on" : "off", privacy: .public)")
        if let sparkle {
            sparkle.setAutomatic(on)
        } else if on {
            Task { await checkIfDue() }
        }
    }

    func checkIfDue() async {
        guard sparkle == nil else { return }
        guard isConfigured, ReleaseCheckSchedule.isDue(autoCheck: autoCheck, lastCheck: lastCheck) else { return }
        await check(automatic: true)
    }

    func check(automatic: Bool) async {
        if let sparkle {
            sparkle.checkNow()
            return
        }
        guard isConfigured, !isChecking else { return }
        Self.log.notice("\(automatic ? "automatic" : "manual", privacy: .public) update check started")
        checkIsAutomatic = automatic
        status = .checking
        let result = await checker.check(location, installed: installed, system: system)
        let now = Date()
        // Every finished attempt counts, so automatic checks stay at most daily even while offline.
        host?.updateSettings { $0.lastUpdateCheck = now }
        switch result {
        case .notConfigured:
            status = .notConfigured
        case .failed(let reason):
            status = .failed(reason)
        case .verdict(let verdict):
            store.save(ReleaseCheckRecord(checkedAt: now, latest: verdict.release))
            status = Self.status(for: verdict)
            if case .available(let release) = verdict {
                host?.handleUpdateAvailable(release)
            }
        }
        checkIsAutomatic = false
    }

    // MARK: Link out

    /// Opens the release's download page in the browser (an explicit click). HTTPS only, checked again here.
    func openDownload(_ release: ReleaseInfo) {
        guard ReleaseFeedFetcher.allowsRedirect(to: release.downloadURL) else {
            Self.log.error("download link refused: not https")
            return
        }
        Self.log.notice("opening the download page for \(release.version, privacy: .public)")
        NSWorkspace.shared.open(release.downloadURL)
    }

    // MARK: Helpers

    private func initialStatus() -> Status {
        if sparkle != nil { return .idle }
        switch location {
        case .notConfigured: return .notConfigured
        case .invalid(let reason): return .misconfigured(reason)
        default: break // configured
        }
        return .idle // the last check's record arrives with `adoptCachedRecord()`, after first paint (M26)
    }

    /// Reads the record of the last check off the main thread and shows its verdict, unless a check has run since
    /// or the feed isn't configured. `update-check.json` is not decoded before the first window is on screen (M26).
    func adoptCachedRecord() async {
        guard sparkle == nil, status == .idle, let installed else { return }
        let store = store
        let record = await Task.detached(priority: .utility) { store.preload(); return store.record }.value
        guard status == .idle, let record else { return }
        let verdict = ReleaseVerdict.judge(record.latest, installed: installed, system: system)
        status = Self.status(for: verdict)
        if case .available(let release) = verdict {
            host?.handleUpdateAvailable(release)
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
