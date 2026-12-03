#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import AppKit
import HousekeepingCore
import os
import SwiftUI

/// `HK_AUTOPILOT=history[:step]` screenshots.
/// - `history:open`: just show History (read-only; empty state on a fresh fixture).
/// - `history:trash`: History filtered to "In the Trash" (read-only; its empty state when nothing is there).
/// - `history` / `history:list`: seed one Cleanup move on the fixture, show it with Put Back,
///   then `Autopilot.actAndUndo` puts it back (HK_AUTOPILOT_UNDO_AFTER, default 8 s).
/// - `history:filter`: the same, filtered to Cleanup.
/// - `history:putback`: seed, open the Put Back sheet from History, confirm after
///   HK_HISTORY_CONFIRM_HOLD seconds (default 4): History's own Put Back is the undo.
/// Seeding acts, so it refuses unless HK_ROOT re-bases every path into a fixture tree.
@MainActor
enum HistoryAutopilot {
    private static let log = Logger(subsystem: "app.housekeeping", category: "autopilot")

    /// The app's setting or the system's, like `reduceMotionEffective`.
    private static func reduceMotion(_ model: AppModel) -> Bool {
        model.settings.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func run(_ step: String, model: AppModel) async {
        let sub = step.hasPrefix("history:") ? String(step.dropFirst("history:".count)) : "list"
        model.navigate(to: .history)
        if sub == "trash", let screen = model.historyScreen {
            try? await Task.sleep(for: .milliseconds(300))
            Motion.perform(reduceMotion(model)) { screen.filter = .inTrash }
            return
        }
        guard let screen = model.historyScreen, sub != "open", sub != "empty" else { return }
        guard model.roots.isOverridden, let flow = model.flow(.cleanup) else {
            log.error("history autopilot: seeding refused, HK_ROOT is not set (it would act on real files)")
            return
        }
        let env = ProcessInfo.processInfo.environment
        flow.startScan()
        guard await Autopilot.waitUntil({ flow.phase == .results }), !flow.selectedItems.isEmpty else { return }

        if sub == "putback" {
            await putBackFromHistory(model, flow, screen, hold: Double(env["HK_HISTORY_CONFIRM_HOLD"] ?? "") ?? 4)
            return
        }
        let undoAfter = Double(env["HK_AUTOPILOT_UNDO_AFTER"] ?? "") ?? 8
        Task {
            await Autopilot.actAndUndo(model, flow, undoAfter: undoAfter)
            _ = await Autopilot.waitUntil({ flow.undoOutcome != nil })
            Motion.perform(reduceMotion(model)) { screen.refresh() }
        }
        guard await Autopilot.waitUntil({ flow.phase == .summary }) else { return }
        Motion.perform(reduceMotion(model)) {
            screen.refresh()
            if sub == "filter" { screen.filter = .module(.cleanup) }
        }
    }

    private static func putBackFromHistory(_ model: AppModel, _ flow: ModuleFlow, _ screen: HistoryModel, hold: Double) async {
        guard model.roots.isOverridden else { return }
        flow.requestTrash(flow.selectedItems)
        flow.confirmTrash()
        guard await Autopilot.waitUntil({ flow.phase == .summary }), let batch = flow.outcome?.batch else { return }
        Motion.perform(reduceMotion(model)) { screen.refresh() }
        try? await Task.sleep(for: .seconds(1))
        if let entry = screen.entries.last(where: { $0.batch == batch }) {
            screen.requestPutBack(entry)
            try? await Task.sleep(for: .seconds(hold))
            screen.confirmPutBack()
            _ = await Autopilot.waitUntil({ screen.report != nil })
        }
        // Safety net: whatever History didn't put back goes back through the flow's own Undo.
        if !model.trash.ledger.entries(inBatch: batch).isEmpty {
            log.notice("history autopilot: batch still in the Trash, undoing through the flow")
            flow.undo()
        }
    }
}
#endif
