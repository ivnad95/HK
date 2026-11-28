#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import AppKit
import HousekeepingCore
import os
import SwiftUI

/// `HK_AUTOPILOT` steps for Performance and Protection screenshots (development only).
///
/// Performance: `landing`, `scanning`, `tasks`, `info`, `confirm`, `ran`, `startup`, `remove`, `login`,
/// `login-loading` (the skeleton rows while macOS asks for a password; view state only, nothing is read).
/// Protection: `landing`, `scanning`, `privacy`, `confirm`, `summary`, `recent`, `wifi`, `permissions`.
/// `scanning` only shows the checking screen (view state; nothing is read or run).
/// Steps that act (`ran`, `remove`, `summary`, `login`) refuse unless HK_ROOT is set. In a development
/// root commands are simulated and read-only ones come from fixture files; moved fixture files are
/// put back with Undo a few seconds later.
@MainActor
enum M5Autopilot {
    private static let log = Logger(subsystem: "app.housekeeping", category: "autopilot")

    static func run(module: ModuleID, step: String, model: AppModel) async {
        switch module {
        case .performance: if let performance = model.performance { await run(performance, step: step) }
        case .protection: if let protection = model.protection { await run(protection, step: step) }
        default: break
        }
        await renderIfRequested(suffix: ["remove", "summary"].contains(step) ? "-undone" : "")
    }

    /// `HK_M5_RENDER=/path/name.png`: draws the main window (and an open sheet, as `name-sheet.png`)
    /// into PNGs. A fallback for reviewing screens while the display is locked and window capture fails.
    private static func renderIfRequested(suffix: String = "") async {
        guard var path = ProcessInfo.processInfo.environment["HK_M5_RENDER"], path.hasSuffix(".png") else { return }
        path = path.replacingOccurrences(of: ".png", with: suffix + ".png")
        try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["HK_M5_RENDER_DELAY"] ?? "") ?? 2))
        guard let window = NSApp.windows.filter(\.isVisible).max(by: { $0.frame.width < $1.frame.width }) else { return }
        write(window, to: path)
        if let sheet = window.attachedSheet { write(sheet, to: path.replacingOccurrences(of: ".png", with: "-sheet.png")) }
    }

    private static func write(_ window: NSWindow, to path: String) {
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        do {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            log.notice("rendered \(path, privacy: .public)")
        } catch {
            log.error("render failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func refuseOutsideFixture(_ roots: Roots, _ step: String) -> Bool {
        guard roots.isOverridden else {
            log.error("autopilot '\(step, privacy: .public)' refused: HK_ROOT is not set")
            return true
        }
        return false
    }

    private static var undoAfter: Double {
        Double(ProcessInfo.processInfo.environment["HK_AUTOPILOT_UNDO_AFTER"] ?? "") ?? 8
    }

    // MARK: Performance

    static func run(_ model: PerformanceModel, step: String) async {
        if step == "landing" { return }
        if step == "scanning" {
            model.currentPath = model.roots.home("Library/LaunchAgents").path
            model.phase = .scanning
            return
        }
        model.scan()
        guard await Autopilot.waitUntil({ model.phase == .results }) else { return }
        switch step {
        case "info":
            model.infoTask = .freePurgeable
        case "confirm":
            model.selectedTasks = [.flushDNS, .freePurgeable, .thinSnapshots]
            model.confirmingTasks = true
        case "ran":
            guard !refuseOutsideFixture(model.roots, step) else { return }
            model.selectedTasks = [.flushDNS, .speedUpMail, .reindexSpotlight]
            model.runSelectedTasks(UserConfirmation()) // simulated in a development root
        case "startup":
            model.section = .backgroundItems
        case "remove":
            guard !refuseOutsideFixture(model.roots, step) else { return }
            model.section = .backgroundItems
            guard let item = model.launchItems.first(where: \.canRemove) else { return }
            model.perform(.init(action: .remove, item: item), UserConfirmation())
            guard await Autopilot.waitUntil({ model.lastRemoval != nil }) else { return }
            await renderIfRequested()
            try? await Task.sleep(for: .seconds(undoAfter))
            model.undoLastRemoval()
        case "login":
            guard !refuseOutsideFixture(model.roots, step) else { return } // the real read asks for a password
            model.section = .loginItems
            model.loadLoginItems()
        case "login-loading":
            model.section = .loginItems
            model.loadingLoginItems = true
        default:
            break
        }
    }

    // MARK: Protection

    static func run(_ model: ProtectionModel, step: String) async {
        if step == "landing" { return }
        if step == "scanning" {
            model.currentPath = model.roots.home("Library/Safari").path
            model.phase = .scanning
            return
        }
        model.scan()
        guard await Autopilot.waitUntil({ model.phase == .results }) else { return }
        let traces = model.report?.traces.filter(\.canSelect) ?? []
        switch step {
        case "privacy":
            model.section = .privacy
            model.selectedTraces = Set(traces.filter { $0.kinds.contains(.cookies) || $0.kinds.contains(.history) }.map(\.id))
        case "confirm":
            model.selectedTraces = Set(traces.filter { $0.kinds.contains(.cookies) }.map(\.id))
            model.selectedRecent = [.documents]
            model.requestTrash()
        case "summary":
            guard !refuseOutsideFixture(model.roots, step) else { return }
            model.selectedTraces = Set(traces.filter { !model.running.contains($0.browser) && $0.kinds.contains(.cookies) }.map(\.id))
            model.selectedRecent = [.documents]
            model.requestTrash()
            model.confirmTrash(UserConfirmation())
            guard await Autopilot.waitUntil({ model.lastBatch != nil }) else { return }
            await renderIfRequested()
            try? await Task.sleep(for: .seconds(undoAfter))
            model.undo()
        case "recent":
            model.section = .recent
            model.selectedRecent = [.documents, .servers]
        case "wifi":
            model.section = .wifi
            model.selectedWiFi = Set(model.report?.wifi.open.prefix(1).map(\.ssid) ?? [])
        case "permissions":
            model.section = .permissions
        default:
            break
        }
    }
}
#endif
