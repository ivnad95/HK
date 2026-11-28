import AppKit
import os

/// A quiet system sound when a move to the Trash or a Put Back finishes (Settings › General › Play sounds).
@MainActor
enum FeedbackSound {
    enum Event {
        case movedToTrash, putBack

        var soundName: NSSound.Name {
            switch self {
            case .movedToTrash: "Glass"
            case .putBack: "Pop"
            }
        }
    }

    private static let log = Logger(subsystem: "app.housekeeping", category: "sound")

    /// Reads the live setting. `AppModel` wires it to `settings.playSounds` (M6 history block).
    static var isEnabled: @MainActor () -> Bool = { false }

#if HOUSEKEEPER_DEV
    /// Development builds: screenshot runs stay silent (the user may be at the Mac).
    private static let isScreenshotRun = ProcessInfo.processInfo.environment["HK_AUTOPILOT"] != nil
#else
    private static let isScreenshotRun = false
#endif

    static func play(_ event: Event) {
        guard isEnabled(), !isScreenshotRun else { return }
        guard let sound = NSSound(named: event.soundName) else {
            log.error("system sound \(event.soundName, privacy: .public) is missing")
            return
        }
        sound.volume = 0.5
        if sound.isPlaying { sound.stop() }
        sound.play()
    }
}
