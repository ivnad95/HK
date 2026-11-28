import HousekeepingCore
import Sparkle

/// Sparkle owns its signed update cycle. Checks follow the user's one setting; downloading and installing still ask.
@MainActor @Observable
final class SparkleUpdateController: NSObject {
    let controller: SPUStandardUpdaterController
    let feedHost: String
    private(set) var canCheckForUpdates = false
    private(set) var lastUpdateCheck: Date?
    private var observations: [NSKeyValueObservation] = []

    init(configuration: SparkleUpdateConfiguration, automatic: Bool) {
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        feedHost = configuration.host
        super.init()
        let updater = controller.updater
        updater.automaticallyChecksForUpdates = automatic
        observations = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
                Task { @MainActor in self?.canCheckForUpdates = change.newValue ?? false }
            },
            updater.observe(\.lastUpdateCheckDate, options: [.initial, .new]) { [weak self] _, change in
                Task { @MainActor in self?.lastUpdateCheck = change.newValue ?? nil }
            },
        ]
    }

    func start() { controller.startUpdater() }

    func checkNow() {
        guard canCheckForUpdates else { return }
        controller.checkForUpdates(nil)
    }

    func setAutomatic(_ on: Bool) {
        controller.updater.automaticallyChecksForUpdates = on
        if on { controller.updater.checkForUpdatesInBackground() }
    }
}
