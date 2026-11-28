#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import AppKit
import HousekeepingCore
import os
import SwiftUI

/// `HK_AUTOPILOT=spaceLens:<step>` for screenshots: `landing`, `landing-min` (smallest window),
/// `scanning`, `map`, `map-min`, `hover`, `select`, `pulse` (selects .ollama once the map is still, for
/// captures of the selection pulse), `files` (folders and files side by side), `drill`, `fly` (opens Music
/// after a pause and goes back, for mid-flight captures), `orbit` (frame-pacing benchmark), `review`,
/// `summary`, `tiny`, `disk`, `stopped`, `unreadable` (a folder that can't be opened).
///
/// Safety: `summary` is the only step that acts. It refuses unless HK_ROOT re-bases every path
/// into a fixture tree, and it puts everything back with Undo a few seconds later.
@MainActor
enum SpaceLensAutopilot {
    private static let log = Logger(subsystem: "app.housekeeping", category: "autopilot")

    static func run(_ step: String, lens: SpaceLensModel, model: AppModel) async {
        log.notice("space lens autopilot step \(step, privacy: .public)")
        let env = ProcessInfo.processInfo.environment
        lens.autopilotHoldsHover = true // the real pointer may rest over the window
        await activate()
        await lens.refreshTargetsNow() // M26 P25: the startup disk and volumes are listed after launch
        // Steps ending in "-min" use the smallest window; the others the default size, whatever size
        // macOS restored from an earlier run.
        resizeWindow(smallest: step.hasSuffix("-min"))
        switch step {
        case "landing-min":
            break
        case "scanning":
            lens.previewScanning(path: model.roots.home("Movies/Holiday 2025/stills/IMG_2014.jpg").path, items: 412_386)
        case "map", "map-min", "hover", "select", "pulse", "files", "drill", "fly", "review", "summary":
            guard await scan(lens, lens.targets.first { $0.kind == .home }) else { return }
            if step == "hover" { // as if the pointer rested on Pictures' lower right: its highlight leans that way
                lens.hovered = lens.node(at: "Pictures")
                lens.glint.tilt = CGVector(dx: 0.55, dy: 0.3)
            }
            if step == "select" {
                for item in [".ollama", "Downloads/toolkit-installer.dmg"] { if let id = lens.node(at: item) { lens.toggle(id) } }
                lens.hovered = lens.node(at: ".ollama")
            }
            if step == "pulse" { // HK_LENS_MOTION_SCALE slows the pulse down
                try? await Task.sleep(for: .seconds(Double(env["HK_AUTOPILOT_PULSE_AFTER"] ?? "") ?? 3))
                if let id = lens.node(at: ".ollama") { lens.toggle(id) }
            }
            if step == "files" { open(lens, ["Movies", "Holiday 2025"]) }
            if step == "drill" {
                open(lens, ["Library", "Caches"])
                lens.hovered = lens.node(at: "Library/Caches/Homebrew")
            }
            if step == "fly" { // flies into Music, then back out (HK_LENS_MOTION_SCALE slows it down)
                try? await Task.sleep(for: .seconds(Double(env["HK_AUTOPILOT_FLY_AFTER"] ?? "") ?? 2))
                open(lens, ["Music"])
                try? await Task.sleep(for: .seconds(Double(env["HK_AUTOPILOT_FLY_BACK_AFTER"] ?? "") ?? 3))
                lens.goBack()
            }
            if step == "review" || step == "summary" {
                open(lens, ["Movies", "Holiday 2025"])
                for item in ["Movies/Holiday 2025/drone-cut.mp4", "Movies/Screen Recordings", "Downloads/toolkit-installer.dmg"] {
                    if let id = lens.node(at: item) { lens.toggle(id) }
                }
                if step == "review" { lens.review() }
            }
            if step == "summary" {
                guard model.roots.isOverridden else {
                    log.error("autopilot 'summary' refused: HK_ROOT is not set, so it would act on real files")
                    return
                }
                lens.confirmTrash()
                guard await Autopilot.waitUntil({ lens.phase == .summary }) else { return }
                try? await Task.sleep(for: .seconds(Double(env["HK_AUTOPILOT_UNDO_AFTER"] ?? "") ?? 8))
                lens.undo()
            }
        case "orbit":
            // Frame pacing while orbiting a full cloud (48 spheres + "smaller items"); results in the log.
            guard await scan(lens, lens.targets.first { $0.kind == .home }) else { return }
            open(lens, ["Developer", "atlas-app", "node_modules"])
            try? await Task.sleep(for: .seconds(2))
            lens.autopilotBench += 1
        case "tiny":
            lens.useFolder(model.roots.home("Documents/Recipes"))
            _ = await scan(lens, lens.target)
        case "unreadable":
            // The fixture's chmod 000 folder: the map and list show their "couldn't read" states. Read-only.
            lens.useFolder(model.roots.home("Developer/locked-vault"))
            _ = await scan(lens, lens.target)
        case "disk":
            _ = await scan(lens, lens.targets.first { $0.kind == .startupDisk })
        case "stopped":
            // A scan stopped part-way (as after a confirmed Stop): partial results stay.
            lens.autopilotStopAfter = Int(env["HK_AUTOPILOT_STOP_AFTER"] ?? "") ?? 120
            _ = await scan(lens, lens.targets.first { $0.kind == .home })
            lens.autopilotStopAfter = nil
        default:
            break
        }
    }

    private static func scan(_ lens: SpaceLensModel, _ target: SpaceTarget?) async -> Bool {
        guard let target else { return false }
        lens.startScan(target)
        return await Autopilot.waitUntil({ lens.phase == .map })
    }

    /// Opens each folder in turn, by name, from the current one.
    private static func open(_ lens: SpaceLensModel, _ folders: [String]) {
        for folder in folders { if let id = lens.node(at: path(lens, folder)) { lens.open(id) } }
    }

    /// Joins the folders opened so far with the next one, for `node(at:)`.
    private static func path(_ lens: SpaceLensModel, _ next: String) -> String {
        guard let tree = lens.tree else { return next }
        let names = tree.ancestry(of: lens.current).dropFirst().map { tree[$0].name }
        return (names + [next]).joined(separator: "/")
    }

    /// The main window at its minimum size (the root view's 980 × 640) or at the app's default size
    /// (1120 × 720, `HousekeepingApp`).
    private static func resizeWindow(smallest: Bool) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        if smallest {
            window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: true)
        } else {
            window.setContentSize(NSSize(width: 1120, height: 720))
        }
        log.notice("space lens autopilot: window \(window.frame.width, privacy: .public) × \(window.frame.height, privacy: .public)")
    }

    /// Screenshots should show the key-window look; macOS may refuse activation while another app is
    /// in use, so ask a few times.
    private static func activate() async {
        for _ in 0..<8 where !NSApp.isActive {
            NSApp.activate()
            NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(250))
        }
        // Someone may be using the Mac while screenshots run: their clicks and drags go to the window
        // underneath instead of selecting, opening or turning things here.
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.ignoresMouseEvents = true
        log.notice("space lens autopilot: window ignores the pointer")
    }
}
#endif
