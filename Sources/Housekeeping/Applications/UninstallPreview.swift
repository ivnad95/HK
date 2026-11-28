#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import Foundation
import HousekeepingCore

/// Screenshot hooks for the uninstall flow (M14), active only under HK_ROOT. They change what's displayed and the pace,
/// never what may be moved: every item still goes through `TrashService.moveToTrash`, and the autopilot undoes the run.
extension UninstallerModel {
    /// `HK_UNINSTALL_PREVIEW=helperDown`: the confirmation shows the first app as needing a helper that isn't connected.
    var previewHelperDown: Bool {
        roots.isOverridden && ProcessInfo.processInfo.environment["HK_UNINSTALL_PREVIEW"] == "helperDown"
    }

    /// `HK_UNINSTALL_STOP_AFTER=<n>`: acts as if Stop was clicked after n items (shows a stopped summary).
    var previewStopAfter: Int? {
        guard roots.isOverridden else { return nil }
        return ProcessInfo.processInfo.environment["HK_UNINSTALL_STOP_AFTER"].flatMap(Int.init)
    }

    /// `HK_UNINSTALL_PACE=<seconds>`: waits that long after each item it tries, so the progress screen can be captured.
    var previewPace: Double? {
        guard roots.isOverridden else { return nil }
        return ProcessInfo.processInfo.environment["HK_UNINSTALL_PACE"].flatMap(Double.init).map { min($0, 5) }
    }

    nonisolated static func helperDownPreview(_ check: UninstallPreflight) -> UninstallPreflight {
        guard let first = check.apps.first else { return check }
        let down = UninstallPreflight.App(plan: first.plan,
                                          bundle: UninstallPreflight.Item(request: first.bundle.request, route: .needsHelper),
                                          files: first.files)
        return UninstallPreflight(apps: [down] + check.apps.dropFirst(),
                                  helper: .unavailable(HelperCallFailure.timedOut(5).message))
    }
}
#endif
