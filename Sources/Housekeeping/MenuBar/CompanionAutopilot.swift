#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import AppKit
import HousekeepingCore
import os
import SwiftUI

/// `HK_AUTOPILOT=companion:<step>` screenshots. Eject and Quit stay clicks; only `cleaned` acts, on HK_ROOT only.
/// - `panel-standin[:state]` (HK_ROOT only): the menu-bar content in `CompanionStandIn`, a panel set up like the real
///   `MenuBarExtra` window (the real one can't be opened from code without private API). The main window is closed and
///   no app-level appearance is set, so the content has to keep itself legible. States:
///   - none: the default view;
///   - `memory`: "Free Memory" (top apps) open;
///   - `found`: scans the fixture for safe junk and shows what it found (nothing moves);
///   - `clean`: the same, then stops at the in-window confirmation (nothing moves);
///   - `cleaned`: confirms, moves the fixture junk to the Trash, shows the result with Undo, then undoes it after
///     `HK_AUTOPILOT_UNDO_AFTER` seconds (default 8). SIGTERM puts it back too (`Autopilot`).
///   - `actions-ram`, `actions-idle`, `actions-dns`: opens that Quick Actions panel (nothing runs);
///   - `actions-idle-list`: the same after counting app use from two hours ago, so the list shows (nothing quits);
///   - `actions-ram-done`, `actions-dns-done`: confirms it. Under HK_ROOT the step is simulated (`SystemChanger`), so
///     neither purge nor the DNS flush runs. Quit Idle Apps is never confirmed here: its list holds real apps.
/// - `popover`, `memory`, `found`, `clean`, `cleaned`: the older names, now the same stand-in states.
/// - `selfcheck` (HK_ROOT only): flips the Dock and menu-bar settings in the fixture's settings file,
///   logs the activation policy and status-item windows after each change, then restores them.
/// `HK_APPEARANCE=light|dark` sets this process's appearance (never the system's), to check either look.
/// Settings tabs: `HK_AUTOPILOT=settings HK_SETTINGS_TAB=notifications|menu`.
@MainActor
enum CompanionAutopilot {
    private static let log = Logger(subsystem: "app.housekeeping", category: "autopilot")
    private static let states: Set<String> = ["default", "memory", "found", "clean", "cleaned", "actions-ram", "actions-idle",
                                              "actions-dns", "actions-ram-done", "actions-dns-done", "actions-idle-list",
                                              // M20 tabs and Live details
                                              "live-cpu", "live-gpu", "live-temperature", "live-battery", "live-network",
                                              "live-disk", "clean-tab", "drives-tab"]

    static func run(_ step: String, model: AppModel) async {
        if step == "selfcheck" {
            guard model.roots.isOverridden else {
                log.error("companion selfcheck refused: HK_ROOT is not set, so it would change real settings")
                return
            }
            await selfCheck(model)
            return
        }
        let state: String = if step.hasPrefix("panel-standin") {
            step.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? "default"
        } else {
            step == "popover" ? "default" : step
        }
        guard states.contains(state) else {
            log.error("unknown companion autopilot step \(step, privacy: .public)")
            return
        }
        guard model.roots.isOverridden else {
            log.error("companion \(step, privacy: .public) refused: the stand-in is for fixture runs (HK_ROOT) only")
            return
        }
        // Unstructured: the stand-in closes the main window, which cancels the view task this runs in.
        Task { @MainActor in await present(state, model: model) }
    }

    private static func present(_ state: String, model: AppModel) async {
        guard let companion = model.companion else { return }
        let vitals = companion.live.vitals
        log.notice("companion stand-in state \(state, privacy: .public)")
        if state == "memory" {
            vitals.tab = .live
            vitals.selected = .memory
            companion.live.showsApps = true
        } else if state.hasPrefix("live-"), let vital = CompanionVitals.Vital(rawValue: String(state.dropFirst(5))) {
            vitals.tab = .live
            vitals.selected = vital
        } else if state == "drives-tab" {
            vitals.tab = .drives
        } else if state != "default" {
            vitals.tab = .clean // the Disk card's clean flow and Quick Actions live there
        }
        await companion.refresh(remeasureTrash: true)
        CompanionStandIn.show(model: model)
        if state.hasPrefix("actions-") {
            await quickAction(state, companion, model: model)
            return
        }
        guard ["found", "clean", "cleaned"].contains(state) else { return }
        await clean(companion, confirm: state != "found", act: state == "cleaned", model: model)
    }

    private static func clean(_ companion: CompanionModel, confirm: Bool, act: Bool, model: AppModel) async {
        let cleaner = companion.cleaner
        try? await Task.sleep(for: .milliseconds(900)) // let the entrance settle
        cleaner.scan()
        guard await Autopilot.waitUntil({ if case .found = cleaner.phase { true } else { false } }) else { return }
        guard confirm else { return }
        try? await Task.sleep(for: .milliseconds(700))
        cleaner.requestClean()
        guard act else { return }
        guard model.roots.isOverridden else {
            log.error("companion 'cleaned' refused: HK_ROOT is not set, so it would act on real files")
            return
        }
        try? await Task.sleep(for: .milliseconds(600))
        cleaner.confirm()
        guard await Autopilot.waitUntil({ if case .cleaned = cleaner.phase { true } else { false } }) else { return }
        let undoAfter = Double(ProcessInfo.processInfo.environment["HK_AUTOPILOT_UNDO_AFTER"] ?? "") ?? 8
        try? await Task.sleep(for: .seconds(undoAfter))
        cleaner.undo()
    }

    private static func quickAction(_ state: String, _ companion: CompanionModel, model: AppModel) async {
        let actions = companion.quickActions
        let action: CompanionQuickActions.Action = state.contains("idle") ? .quitIdle : state.contains("dns") ? .flushDNS : .freeMemory
        if state == "actions-idle-list" { actions.backdateWatching(by: 2 * 3600) }
        try? await Task.sleep(for: .milliseconds(900)) // let the entrance settle
        actions.toggle(action)
        guard state.hasSuffix("-done"), action != .quitIdle else { return }
        guard model.roots.isOverridden else {
            log.error("companion \(state, privacy: .public) refused: HK_ROOT is not set, so the step wouldn't be simulated")
            return
        }
        try? await Task.sleep(for: .milliseconds(700))
        actions.confirm()
    }

    private static func selfCheck(_ model: AppModel) async {
        let original = model.settings
        var lines: [String] = []
        func state() -> String {
            let policy = NSApp.activationPolicy() == .regular ? "regular" : NSApp.activationPolicy() == .accessory ? "accessory" : "other"
            let items = NSApp.windows.filter { String(describing: type(of: $0)) == "NSStatusBarWindow" && $0.isVisible }.count
            return "policy \(policy), visible status windows \(items)"
        }
        lines.append("start: " + state())
        model.updateSettings { $0.showDockIcon = false }
        try? await Task.sleep(for: .milliseconds(800))
        lines.append("dock off: " + state())
        model.updateSettings { $0.menuBar.showMenuBarExtra = false }
        try? await Task.sleep(for: .milliseconds(800))
        lines.append("dock off + menu bar off: " + state())
        model.updateSettings { $0.menuBar.showMenuBarExtra = true }
        try? await Task.sleep(for: .milliseconds(800))
        lines.append("menu bar back: " + state())
        model.updateSettings { $0 = original }
        try? await Task.sleep(for: .milliseconds(800))
        lines.append("restored: " + state())
        model.companion?.runSmartCare(host: model)
        lines.append("run smart care selects it: \(model.selectedModule == .smartCare)")
        lines.append("notifications: \(String(describing: model.companion?.notifications.authorization))")
        log.notice("companion selfcheck: \(lines.joined(separator: " | "), privacy: .public)")
    }
}
#endif
