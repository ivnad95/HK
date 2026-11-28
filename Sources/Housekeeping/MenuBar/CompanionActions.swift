import AppKit
import HousekeepingCore
import SwiftUI

/// What the companion does on a click: open things, run Smart Care, eject a drive.
extension CompanionModel {
#if HOUSEKEEPER_DEV
    /// Development builds under a fixture root: the drives are fixture folders, so Eject is turned off.
    var isDevelopmentRoot: Bool { roots.isOverridden }
#endif

    /// Brings the main window forward, or opens a new one when it was closed.
    func showMainWindow() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: Self.isMainWindow), window.isVisible || window.isMiniaturized {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else if let openMainWindowAction {
            openMainWindowAction(id: "main")
        } else {
            Self.log.notice("no main window to show and no openWindow action captured yet")
        }
    }

    /// Settings, as a page in the main window (M23: one body, not a second window).
    func openSettingsPage() {
        showMainWindow()
        hostModel?.showSettings()
    }

    /// Shows the What's New update sheet in the main window.
    func openUpdateSheet() {
        showMainWindow()
        hostModel?.showingUpdateSheet = true
    }

    static func isMainWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.hasPrefix("main") == true
    }

    /// Opens Smart Care and starts a fresh scan. Old results and summaries make way (M22 D8); a review or a move in
    /// progress is left alone, so nothing the user is choosing is thrown away.
    func runSmartCare(host: AppModel) {
        showMainWindow()
        host.showModule(.smartCare)
        guard let flow = host.flow(.smartCare) else { return }
        if flow.phase == .results || flow.phase == .summary { flow.startOver() }
        if flow.phase == .landing { flow.startScan() }
    }

    func eject(_ drive: ExternalDrive) {
#if HOUSEKEEPER_DEV
        guard !isDevelopmentRoot else {
            setEjectError("Fixture drives under the development root can't be ejected.", for: drive.id)
            return
        }
#endif
        guard !ejecting.contains(drive.id) else { return }
        markEjecting(drive.id, true)
        setEjectError(nil, for: drive.id)
        let url = drive.ejectURL
        Self.log.notice("ejecting \(url.path, privacy: .public) on user request")
        Task {
            let failure: String? = await runBlocking {
                do {
                    try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            markEjecting(drive.id, false)
            if let failure {
                Self.log.error("eject failed: \(failure, privacy: .public)")
                setEjectError(failure, for: drive.id)
            }
            await refresh(remeasureTrash: false)
        }
    }

    /// A click on one of our notifications.
    func open(_ alert: CompanionAlert?) {
        guard let host = hostModel else { return }
        switch alert {
        case .trashTooLarge?:
            host.openTrash()
        case .smartCareReminder?:
            showMainWindow()
            host.showModule(.smartCare)
        case .lowDiskSpace?:
            showMainWindow()
            host.showModule(.cleanup)
        case .lowMemory?:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
        case .driveConnected?, nil:
            showMainWindow()
        }
    }
}

extension CompanionModel {
    /// Opens Cleanup in the main window (and starts its scan from the landing page) for the full review.
    func openCleanup() {
        guard let host = hostModel else { return }
        showMainWindow()
        host.showModule(.cleanup)
        if let flow = host.flow(.cleanup), flow.phase == .landing { flow.startScan() }
    }
}
