#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import AppKit
import os
import SwiftUI

/// A stand-in for the real `MenuBarExtra` window, for fixture screenshots only (`companion:panel-standin`).
///
/// The real window can't be opened from code without private API, so this panel hosts the exact same root view
/// (`CompanionMenuContent`) in a window set up like a menu-bar window:
/// - borderless and non-activating, at the status-bar level, with a shadow and a clear window background, so nothing
///   behind the content is painted by us;
/// - placed top right, just under the menu bar, and kept anchored there when the content grows or shrinks;
/// - rounded like a menu-bar window (the system clips the real one; here the content view's layer does).
///
/// The main window is closed first, and any app-level appearance is cleared, so neither the main window's
/// `preferredColorScheme(.dark)` nor an app pin can make the content look right. Whatever keeps it dark and legible
/// has to come from the content itself, as in the real window. `HK_APPEARANCE=light|dark` then sets this process's
/// appearance (never the system's).
@MainActor
enum CompanionStandIn {
    private static let log = Logger(subsystem: "app.housekeeping", category: "autopilot")
    private static var panel: StandInPanel?
    private static var resizeObserver: NSObjectProtocol?

    /// The corner radius the stand-in clips to (an assumption: the system decides the real one).
    static let cornerRadius: CGFloat = 16
    /// Gap under the menu bar, and from the right edge of the screen (roughly where status items sit).
    static let topGap: CGFloat = 5
    static let rightInset: CGFloat = 96

    static func show(model: AppModel) {
        // A hosting controller, so the panel follows the content's ideal size (like the real menu-bar window):
        // `preferredContentSize` tracks the root view and the window resizes with it.
        let hosting = NSHostingController(rootView: CompanionMenuContent(model: model))
        hosting.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        hosting.safeAreaRegions = []
        hosting.view.wantsLayer = true
        hosting.view.layer?.cornerRadius = cornerRadius
        hosting.view.layer?.cornerCurve = .continuous
        hosting.view.layer?.masksToBounds = true

        let window = StandInPanel(contentRect: NSRect(origin: .zero, size: hosting.view.fittingSize),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .statusBar
        window.hasShadow = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.title = "HouseKeeper menu-bar stand-in"
        window.contentViewController = hosting

        closeMainWindows()
        applyAppearance()
        anchor(window)
        window.makeKeyAndOrderFront(nil)
        panel = window
        resizeObserver.map(NotificationCenter.default.removeObserver)
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window,
                                                                queue: .main) { _ in
            MainActor.assumeIsolated {
                guard let panel else { return }
                anchor(panel)
                panel.invalidateShadow()
            }
        }
        keepKey(window)
        log.notice("""
            stand-in shown: app appearance \(NSApp.appearance?.name.rawValue ?? "none (follows the system)", privacy: .public), \
            effective \(NSApp.effectiveAppearance.name.rawValue, privacy: .public); \
            panel appearance \(window.appearance?.name.rawValue ?? "none", privacy: .public), \
            effective \(window.effectiveAppearance.name.rawValue, privacy: .public); \
            frame \(NSStringFromRect(window.frame), privacy: .public)
            """)
        Task { @MainActor in
            // Once the content has pinned itself (the window reader runs when the view joins the window).
            try? await Task.sleep(for: .seconds(1))
            log.notice("""
                stand-in after 1 s: panel appearance \(window.appearance?.name.rawValue ?? "none", privacy: .public), \
                effective \(window.effectiveAppearance.name.rawValue, privacy: .public); \
                app effective \(NSApp.effectiveAppearance.name.rawValue, privacy: .public)
                """)
        }
    }

    /// The main window's `preferredColorScheme(.dark)` must not leak into the stand-in: close it (not just hide it).
    private static func closeMainWindows() {
        for window in NSApp.windows where CompanionModel.isMainWindow(window) { window.close() }
    }

    /// No app-level pin: clear whatever is set, then apply `HK_APPEARANCE` (this process only).
    private static func applyAppearance() {
        if let pinned = NSApp.appearance {
            log.notice("stand-in: clearing app-level appearance \(pinned.name.rawValue, privacy: .public)")
        }
        NSApp.appearance = nil
        switch ProcessInfo.processInfo.environment["HK_APPEARANCE"] {
        case "light"?: NSApp.appearance = NSAppearance(named: .aqua)
        case "dark"?: NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
    }

    /// Top right, just under the menu bar; the top edge stays put when the content changes height.
    private static func anchor(_ window: NSWindow) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let size = window.frame.size
        let origin = NSPoint(x: visible.maxX - rightInset - size.width, y: visible.maxY - topGap - size.height)
        if window.frame.origin != origin { window.setFrameOrigin(origin) }
    }

    /// The real menu-bar window is key while it's open; keep the stand-in key for the screenshots.
    private static func keepKey(_ window: NSWindow) {
        Task { @MainActor in
            for _ in 0..<8 {
                try? await Task.sleep(for: .seconds(2))
                if window.isVisible, !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
            }
        }
    }
}

/// Borderless panels can't become key by default; the menu-bar window can (its buttons and shortcuts work).
final class StandInPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
#endif
