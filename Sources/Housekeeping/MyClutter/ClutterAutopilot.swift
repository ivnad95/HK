#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import HousekeepingCore
import os
import SwiftUI

/// `HK_AUTOPILOT=myClutter:<step>` for screenshots: `landing`, `folder`, `scanning`, `results`, `large`,
/// `duplicates`, `keepone` (clicks a keeper: the click is refused), `similar`, `downloads`, `confirm`, `summary`,
/// `empty` (scans a small fixture folder with nothing to tidy: the empty results state).
/// Only `summary` acts, only under HK_ROOT (see `Autopilot.actAndUndo`), and it undoes itself.
@MainActor
enum ClutterAutopilot {
    private static let log = Logger(subsystem: "app.housekeeping", category: "autopilot")

    static func run(step: String, model: AppModel) async {
        guard let clutter = model.clutter, let flow = model.flow(.myClutter) else { return }
        log.notice("my clutter autopilot step \(step, privacy: .public)")
        switch step {
        case "landing":
            return
        case "folder":
            // Landing with a chosen folder, then a refused one (outside HK_ROOT): shows "Use Home"
            // and the warning. Read-only: nothing is scanned. Fixture roots only.
            guard model.roots.isOverridden else { return }
            clutter.setTarget(model.roots.home("Pictures/Trips"))
            clutter.setTarget(URL(fileURLWithPath: "/Users/Shared"))
            return
        case "scanning":
            flow.previewScanning(path: model.roots.home("Pictures/Trips/2025 Lisbon/IMG_4821.heic").path, items: 18_342)
            return
        case "empty":
            guard model.roots.isOverridden else { return }
            clutter.setTarget(model.roots.home("Documents/Recipes")) // read-only scan below
        default:
            break
        }
        flow.startScan()
        guard await Autopilot.waitUntil({ flow.phase == .results }) else { return }
        switch step {
        case "large":
            focus(flow, lens: ClutterCatalog.large, category: "large.archives")
        case "duplicates":
            focus(flow, lens: ClutterCatalog.duplicates, category: "dupes.documents")
        case "keepone":
            focus(flow, lens: ClutterCatalog.duplicates, category: "dupes.documents")
            // Select every copy of the first set, then click its keeper: the model refuses the last copy.
            guard let category = flow.focusedCategory, let section = clutter.sections(category, flow: flow).first,
                  let keeper = section.items.first(where: { $0.id == section.group.keeper }) else { return }
            clutter.select(section.items, flow: flow)
            clutter.toggle(keeper, flow: flow)
            log.notice("keeper selected after click: \(flow.isSelected(keeper), privacy: .public)")
        case "similar":
            focus(flow, lens: ClutterCatalog.similar, category: ClutterCatalog.similarImages.id)
        case "downloads":
            let biggest = flow.result?.categories.filter { $0.id.hasPrefix("downloads.") }.max { $0.items.count < $1.items.count }
            focus(flow, lens: ClutterCatalog.downloads, category: biggest?.id)
        case "confirm":
            flow.requestTrash(flow.selectedItems)
        case "summary":
            let env = ProcessInfo.processInfo.environment
            await Autopilot.actAndUndo(model, flow, undoAfter: Double(env["HK_AUTOPILOT_UNDO_AFTER"] ?? "") ?? 8)
        default:
            break
        }
    }

    private static func focus(_ flow: ModuleFlow, lens: CategoryGroup, category: String?) {
        flow.review(group: lens)
        if let category, flow.result?.categories.contains(where: { $0.id == category && !$0.items.isEmpty }) == true {
            flow.focusedCategoryID = category
        }
    }
}
#endif
