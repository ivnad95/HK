import HousekeepingCore
import SwiftUI

/// Picks each module's root view and (development builds only) its screenshot autopilot steps.
///
/// Integration points for parallel milestones: each module owns exactly its own `case` block
/// below. Keep the blank lines between blocks so independent edits merge cleanly.
struct ModuleRouter: View {
    @Environment(AppModel.self) private var model
    let module: ModuleID

    var body: some View {
        switch module {
        case .cleanup:
            if let flow = model.flow(.cleanup) { ModuleFlowView(flow: flow) }

        case .spaceLens:
            // M2: Space Lens root view.
            if let lens = model.spaceLens { SpaceLensView(model: lens) }

        case .myClutter:
            if let clutter = model.clutter, let flow = model.flow(.myClutter) {
                ClutterRootView(flow: flow, model: clutter)
            }

        case .applications:
            // M4: Applications root view.
            if let applications = model.applications { ApplicationsView(model: applications) }

        case .performance:
            // M5: Performance root view.
            if let performance = model.performance { PerformanceView(model: performance) }

        case .protection:
            // M5: Protection root view.
            if let protection = model.protection { ProtectionView(model: protection) }

        case .smartCare:
            // M6: Smart Care root view.
            if let smartCare = model.smartCare { SmartCareView(model: smartCare) }
        }
    }

#if HOUSEKEEPER_DEV
    /// Module-specific `HK_AUTOPILOT` steps, written `<module>:<step>` (e.g. `spaceLens:map`). Development builds only.
    /// Steps that act must check `model.roots.isOverridden` first, like `Autopilot.actAndUndo`.
    @MainActor
    static func autopilot(module: ModuleID, step: String, model: AppModel) async {
        model.navigate(to: .module(module))
        switch module {
        case .spaceLens:
            if let lens = model.spaceLens { await SpaceLensAutopilot.run(step, lens: lens, model: model) }

        case .myClutter:
            await ClutterAutopilot.run(step: step, model: model)

        case .applications:
            await ApplicationsAutopilot.run(step: step, model: model) // M4

        case .performance, .protection:
            await M5Autopilot.run(module: module, step: step, model: model) // M5

        case .smartCare:
            await SmartCareAutopilot.run(step: step, model: model) // M6

        case .cleanup:
            break
        }
    }
#endif
}
