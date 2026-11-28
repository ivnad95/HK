#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import AppKit
import HousekeepingCore
import os
import SwiftUI

/// `HK_AUTOPILOT=applications:<step>` for screenshots: `list`, `suspicious`, `expanded`, `confirm`,
/// `summary`, `updates`, `leftovers`, `leftoversReview`, `trashOffer`, `trashOfferReview`, and the read-only
/// previews `scanning` (the listing screen, which is normally gone in milliseconds), `updatesIntro`,
/// `loading` (an app opened before its related files are found: placeholder rows), `search` and `updatesChecking`.
/// Steps that act or read feeds refuse to run unless HK_ROOT points at a fixture; `summary` undoes itself.
/// `HK_AUTOPILOT_WINDOW=<width>x<height>` resizes the main window's content first (layout checks at the minimum size).
@MainActor
enum ApplicationsAutopilot {
    private static let log = Logger(subsystem: "app.housekeeping", category: "autopilot")

    static func run(step: String, model: AppModel) async {
        guard let apps = model.applications else { return }
        let env = ProcessInfo.processInfo.environment
        let fixtureOnly: Set<String> = ["summary", "updates", "trashOffer", "trashOfferReview"]
        if fixtureOnly.contains(step) && !model.roots.isOverridden {
            log.error("autopilot 'applications:\(step, privacy: .public)' refused: HK_ROOT is not set")
            return
        }
        if let size = env["HK_AUTOPILOT_WINDOW"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2,
           let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
            window.setContentSize(NSSize(width: size[0], height: size[1]))
        }
        if step == "landing" { return }
        if step == "scanning" {
            apps.scanPath = model.roots.path("/Applications/Inkwell.app").path
            apps.phase = .scanning
            return
        }
        if step == "trashOffer" || step == "trashOfferReview" {
            await apps.trashOffer.prepare(model.roots.home(".Trash/Old Sketcher.app"))
            if step == "trashOfferReview" { apps.trashOffer.review() }
            return
        }
        apps.startScan()
        guard await Autopilot.waitUntil({ apps.phase == .ready }) else { return }
        let uninstaller = apps.uninstaller
        let target = env["HK_AUTOPILOT_APP"] ?? "Inkwell"
        switch step {
        case "suspicious":
            uninstaller.facet = .suspicious
        case "expanded", "confirm", "summary":
            guard let app = uninstaller.apps.first(where: { $0.name == target }) else { return }
            uninstaller.toggleExpanded(app)
            _ = await Autopilot.waitUntil({ uninstaller.components[app.id] != nil && !uninstaller.measuring.contains(app.id) })
            uninstaller.toggle(app)
            guard step != "expanded" else { return }
            uninstaller.requestUninstall()
            guard await Autopilot.waitUntil({ uninstaller.pendingPlans != nil }) else { return }
            guard step == "summary" else { return }
            uninstaller.confirmUninstall()
            guard await Autopilot.waitUntil({ uninstaller.step == .summary }) else { return }
            try? await Task.sleep(for: .seconds(Double(env["HK_AUTOPILOT_UNDO_AFTER"] ?? "") ?? 8))
            uninstaller.undo()
        case "updates":
            apps.tab = .updates
            apps.updates.check(uninstaller.apps)
        case "updatesIntro":
            apps.tab = .updates
        case "loading":
            // Preview only: shows the app opened without starting the lookup, so the placeholders stay.
            guard let app = uninstaller.apps.first(where: { $0.name == target }) else { return }
            uninstaller.expanded.insert(app.id)
        case "search":
            // Preview only: the list filtered by a typed search.
            uninstaller.search = env["HK_AUTOPILOT_SEARCH"] ?? "Ma"
        case "updatesChecking":
            // Preview only: the progress screen at a fixed point; no feed is read.
            apps.tab = .updates
            apps.updates.state = .checking(done: 1, total: 3)
        case "leftovers", "leftoversReview":
            apps.tab = .leftovers
            guard await Autopilot.waitUntil({ apps.leftovers.phase == .results }) else { return }
            if step == "leftoversReview" {
                let group = env["HK_AUTOPILOT_GROUP"].flatMap { id in apps.leftovers.result?.groups.first { $0.id == id } }
                apps.leftovers.review(group: group)
            }
        default:
            break
        }
    }
}
#endif
