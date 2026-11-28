import HousekeepingCore
import SwiftUI

/// My Clutter's own screens around the shared flow (scanning, confirm, acting and summary are reused).
struct ClutterRootView: View {
    @Bindable var flow: ModuleFlow
    let model: ClutterModel
    @Environment(AppModel.self) private var appModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ZStack {
            switch flow.phase {
            case .landing: ClutterLandingView(model: model, flow: flow).transition(.blurFade)
            case .scanning: ScanningView(flow: flow).transition(.blurFade)
            case .results: ClutterResultsView(model: model, flow: flow).transition(.blurFade)
            case .review: ClutterReviewView(model: model, flow: flow).transition(.blurFade)
            case .acting: ActingView(flow: flow).transition(.blurFade)
            case .summary: SummaryView(flow: flow).transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: flow.phase)
        .sheet(item: Binding(get: { flow.pendingTrash.map(PendingTrash.init) },
                             set: { if $0 == nil { flow.pendingTrash = nil } })) { pending in
            ConfirmTrashSheet(flow: flow, items: pending.items)
        }
        // Sidebar badge: what the last scan found that's still listed (unknown until a scan; Done keeps it).
        .onChange(of: flow.result.map { ClutterResultsView.lookThroughTotal($0) }, initial: true) { _, total in
            if let total { appModel.moduleBadges[.myClutter] = BadgeText.bytes(total) }
        }
    }
}
