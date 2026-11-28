#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import HousekeepingCore
import SwiftUI

/// `HK_AUTOPILOT=smartCare:<step>` for screenshots: `landing`, `scanning`, `results`, `review`,
/// `confirm`, `summary`. Only `summary` acts, only under HK_ROOT, and it puts everything back.
@MainActor
enum SmartCareAutopilot {
    static func run(step: String, model: AppModel) async {
        guard let smartCare = model.smartCare else { return }
        let flow = smartCare.flow!
        let env = ProcessInfo.processInfo.environment
        switch step {
        case "scanning":
            await smartCare.previewScanning()
        case "results", "review", "confirm", "summary":
            flow.startScan()
            guard await Autopilot.waitUntil({ flow.phase == .results }) else { return }
            if step == "review" || step == "confirm" {
                let group = env["HK_AUTOPILOT_GROUP"].flatMap { id in flow.result?.groups.first { $0.id == id } }
                flow.review(group: group)
            }
            if step == "confirm" { flow.requestTrash(flow.selectedItems) }
            if step == "summary" {
                await Autopilot.actAndUndo(model, flow, undoAfter: Double(env["HK_AUTOPILOT_UNDO_AFTER"] ?? "") ?? 8)
            }
        default: // landing
            break
        }
    }
}
#endif
