#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import AppKit
import HousekeepingCore
import SwiftUI

/// Screenshot hooks for the sidebar, active only with `HK_AUTOPILOT`. Only the last one saves anything:
/// - `HK_SIDEBAR=expanded` keeps the sidebar expanded for this run (in memory; the settings file is untouched);
/// - `HK_SIDEBAR_HOVER=<module id>|home|utilities|history|settings|toggle|disk` shows that hover label;
/// - `HK_WINDOW=min|default|wide` sizes the window while preserving the frame saved at launch;
/// - `HK_SIDEBAR_TOGGLE_AT=3,5` clicks the sidebar button at those seconds (saves, so only under a scratch HK_ROOT).
@MainActor
enum SidebarAutopilot {
    private static let env = ProcessInfo.processInfo.environment
    private static let active = env["HK_AUTOPILOT"] != nil
    private static var frameGuard: (any NSObjectProtocol)?

    static let dockHoverIndex: Int? = active ? env["HK_DOCK_HOVER"].flatMap(Int.init) : nil
    static let forceReduceMotion = active && env["HK_REDUCE_MOTION"] == "1"

    static let hover: SidebarTarget? = {
        guard active, let value = env["HK_SIDEBAR_HOVER"] else { return nil }
        switch value {
        case "home": return .home
        case "utilities": return .utilities
        case "history": return .history
        case "settings": return .settings
        case "toggle": return .toggle
        case "disk": return .disk
        default: return ModuleID(rawValue: value).map { .module($0) }
        }
    }()

    static func apply(_ model: AppModel) async {
        guard active else { return }
        if env["HK_SIDEBAR"] == "expanded" {
            Task {
                // Some steps reload settings from disk (e.g. Smart Care records its run): re-apply for a minute.
                for _ in 0..<600 {
                    if !model.settings.keepSidebarExpanded { model.settings.keepSidebarExpanded = true }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        if let times = env["HK_SIDEBAR_TOGGLE_AT"], model.roots.isOverridden {
            // Clicks the sidebar button at these seconds after launch (saves the setting under HK_ROOT, so use a
            // scratch root, not the shared fixture).
            Task {
                var elapsed = 0.0
                for time in times.split(separator: ",").compactMap({ Double($0) }) {
                    try? await Task.sleep(for: .seconds(max(0, time - elapsed)))
                    elapsed = time
                    model.setSidebarExpanded(model.isSidebarCollapsed)
                }
            }
        }
        guard let size = env["HK_WINDOW"] else { return }
        for _ in 0..<20 {
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
                keepLaunchFrameSaved(window)
                if size == "min" {
                    window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: true)
                } else if size == "wide", let visibleFrame = window.screen?.visibleFrame {
                    let width = min(1380, visibleFrame.width)
                    let height = min(780, visibleFrame.height)
                    window.setFrame(NSRect(x: visibleFrame.midX - width / 2, y: visibleFrame.midY - height / 2,
                                           width: width, height: height), display: true)
                } else {
                    window.setContentSize(NSSize(width: 1120, height: 720))
                }
                // Screenshots show the key-window look; macOS may refuse while someone uses another app.
                for _ in 0..<8 where !NSApp.isActive {
                    NSApp.activate()
                    window.makeKeyAndOrderFront(nil)
                    try? await Task.sleep(for: .milliseconds(250))
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// SwiftUI saves the window frame on every resize (even with the autosave name cleared), and the next launch,
    /// including other screenshot runs, would open at this size. For the rest of this run, whenever the saved
    /// frame changes, put back the one saved at launch.
    private static func keepLaunchFrameSaved(_ window: NSWindow) {
        guard frameGuard == nil, !window.frameAutosaveName.isEmpty else { return }
        let key = "NSWindow Frame \(window.frameAutosaveName)"
        let launchFrame = UserDefaults.standard.string(forKey: key)
        frameGuard = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                            queue: .main) { _ in
            let defaults = UserDefaults.standard
            guard defaults.string(forKey: key) != launchFrame else { return }
            if let launchFrame { defaults.set(launchFrame, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }
}
#endif
