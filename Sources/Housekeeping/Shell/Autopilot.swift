#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import AppKit
import HousekeepingCore
import os
import SwiftUI

/// Development-only navigation for screenshots, driven by `HK_AUTOPILOT`:
/// `landing`, `scanning`, `results`, `review`, `confirm`, `summary`, `settings`, `module:<id>`.
///
/// Safety: `summary` is the only step that acts, and it refuses to run unless HK_ROOT
/// re-bases every path into a fixture tree. It puts everything back (Undo) a few seconds later.
@MainActor
enum Autopilot {
    private static let log = Logger(subsystem: "app.housekeeping", category: "autopilot")

    /// `HK_SCROLL=end` (with HK_AUTOPILOT): results open scrolled to the end, to see content under the header.
    static let scrollToEnd = ProcessInfo.processInfo.environment["HK_AUTOPILOT"] != nil
        && ProcessInfo.processInfo.environment["HK_SCROLL"] == "end"

    /// `HK_REVIEW_EXPAND=loaded|skeleton` (with HK_AUTOPILOT): review folders open expanded; `skeleton` keeps
    /// their loading placeholders on screen (the read-only listing isn't started).
    static let reviewExpand: String? = ProcessInfo.processInfo.environment["HK_AUTOPILOT"] != nil
        ? ProcessInfo.processInfo.environment["HK_REVIEW_EXPAND"] : nil

    static func run(_ model: AppModel, openSettings: OpenSettingsAction) async {
        let env = ProcessInfo.processInfo.environment
        guard let step = env["HK_AUTOPILOT"], let flow = model.flow(.cleanup) else { return }
        log.notice("autopilot step \(step, privacy: .public)")
        NSApplication.shared.activate(ignoringOtherApps: true) // screenshots show the active-window look
        if model.roots.isOverridden {
            putBackOnTermination(model)
            quitAfterTimeToLive(env)
        }
        try? await Task.sleep(for: .milliseconds(400))

        if step.hasPrefix("module:"), let module = ModuleID(rawValue: String(step.dropFirst(7))) {
            model.selectedModule = module
            return
        }
        // `<module>:<step>` goes to the module's own handler.
        if let colon = step.firstIndex(of: ":"), let module = ModuleID(rawValue: String(step[..<colon])) {
            await ModuleRouter.autopilot(module: module, step: String(step[step.index(after: colon)...]), model: model)
            return
        }
        if step == "history" || step.hasPrefix("history:") { // M6 history worker
            await HistoryAutopilot.run(step, model: model)
            return
        }

        if step.hasPrefix("companion:") { // M6 companion worker
            await CompanionAutopilot.run(String(step.dropFirst("companion:".count)), model: model)
            return
        }


        switch step {
        case "render:spheres": // M26: the sphere look to a PNG, no window needed
            SphereRenderProbe.write(to: env["HK_RENDER_OUT"] ?? "/tmp/hk-spheres.png")
            NSApplication.shared.terminate(nil)
        case "scanning":
            flow.previewScanning(path: model.roots.home("Library/Caches/com.example.browser/Cache_Data/f_01a2b3").path,
                                 items: 48_213)
        case "settings":
            model.showSettings(ProcessInfo.processInfo.environment["HK_SETTINGS_TAB"])
        case "emptyTrash": // M24: the sidebar's Empty Trash confirm (the fixture's Trash holds a file)
            model.selectedModule = .cleanup
            try? await Task.sleep(for: .seconds(1)) // the disk monitor measures the Trash first
            model.showingEmptyTrash = true
        case "results", "review", "confirm", "summary":
            flow.startScan()
            guard await waitUntil({ flow.phase == .results }) else { return }
            if step == "review" || step == "confirm" {
                let group = env["HK_AUTOPILOT_GROUP"].flatMap { id in flow.result?.groups.first { $0.id == id } }
                flow.review(group: group)
                if let category = env["HK_AUTOPILOT_CATEGORY"] { flow.focusedCategoryID = category } // M18
            }
            // M18: `HK_AUTOPILOT_SELECT=all` ticks everything first, so the sheet shows open apps and skipped items.
            if step == "confirm" && env["HK_AUTOPILOT_SELECT"] == "all" { flow.selectAll() }
            if step == "confirm" { flow.requestTrash(flow.selectedItems) }
            if step == "summary" { await actAndUndo(model, flow, undoAfter: Double(env["HK_AUTOPILOT_UNDO_AFTER"] ?? "") ?? 8) }
        default:
            break
        }
    }

    static func actAndUndo(_ model: AppModel, _ flow: ModuleFlow, undoAfter: Double) async {
        guard model.roots.isOverridden else {
            log.error("autopilot 'summary' refused: HK_ROOT is not set, so it would act on real files")
            return
        }
        flow.requestTrash(flow.selectedItems)
        flow.confirmTrash()
        guard await waitUntil({ flow.phase == .summary }) else { return }
        try? await Task.sleep(for: .seconds(undoAfter))
        flow.undo()
    }

    private static var terminationSource: DispatchSourceSignal?

    /// `shoot.sh` stops the app with SIGTERM, possibly before a step's timed Undo (e.g. when a capture
    /// fails). Under a fixture root, put back every batch this run moved to the Trash before quitting,
    /// for every module, so the real Trash never keeps fixture items.
    private static func putBackOnTermination(_ model: AppModel) {
        // Captured now, at install time (a lazy static would be initialised inside the handler).
        let installedAt = Date()
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                let batches = Set(model.trash.ledger.all.filter { $0.date >= installedAt }.map(\.batch))
                for batch in batches {
                    let undo = model.trash.undo(batch: batch)
                    log.notice("autopilot: put back \(undo.restored.count) items before quitting")
                }
            }
            exit(0)
        }
        source.resume()
        terminationSource = source
    }

    /// Fixture instances end themselves (default after 10 min, `HK_AUTOPILOT_TTL` seconds), so a forgotten test
    /// run can't leave a stray app and menu-bar icon behind. Goes through SIGTERM, so fixture moves are put back.
    private static func quitAfterTimeToLive(_ env: [String: String]) {
        let seconds = Double(env["HK_AUTOPILOT_TTL"] ?? "") ?? 600
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            log.notice("autopilot: time to live reached, quitting")
            kill(getpid(), SIGTERM)
        }
    }

    static func waitUntil(_ condition: () -> Bool, timeout: Duration = .seconds(60)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
    }
}

extension ModuleFlow {
    /// Shows the scanning screen with a fixed path, for screenshots only (no scan runs).
    func previewScanning(path: String, items: Int) {
        currentPath = path
        itemsVisited = items
        phase = .scanning
    }
}
#endif
