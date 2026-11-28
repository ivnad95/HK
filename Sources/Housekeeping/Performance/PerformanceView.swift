import HousekeepingCore
import SwiftUI

/// Root view of the Performance module.
struct PerformanceView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: PerformanceModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ZStack {
            switch model.phase {
            case .landing:
                M5Landing(module: .performance) { model.scan() }
                    .transition(.blurFade)
            case .scanning:
                M5Scanning(module: .performance, path: model.currentPath).transition(.blurFade)
            case .results:
                PerformanceResultsView(model: model).transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: model.phase)
        .onAppear {
            // The sidebar badge follows every new report, also when one arrives while another module is open.
            let app = app
            model.onBadgeChange = { [weak app] badge in app?.moduleBadges[.performance] = badge }
        }
    }
}

/// One page: the maintenance task cards, then the login items and background items cards. Running the selected
/// tasks is the page's one primary action, in the header; the Login Items Settings link sits in its card.
private struct PerformanceResultsView: View {
    @Bindable var model: PerformanceModel

    var body: some View {
        let count = model.selectedTasks.count
        let denied = !(model.report?.launchItems.deniedFolders.isEmpty ?? true)
        M5ResultsPage(module: .performance, subtitle: subtitle(count), section: model.section,
                      scannedSeconds: model.report.map { $0.finishedAt.timeIntervalSince($0.startedAt) },
                      onScanAgain: { model.scan() }) {
            Button(count > 1 ? "Run \(count) Tasks…" : "Run Task…") { model.confirmingTasks = true }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(count == 0 || model.runningTask != nil)
                .help("Shows the exact commands first")
                .accessibilityHint(count == 0 ? "Select tasks first" : "Asks for confirmation before anything runs")
        } content: {
            if denied && !model.launchItems.isEmpty { PermissionBanner() } // with nothing listed, the empty state carries the link
            MaintenanceSection(model: model)
            LoginItemsCard(model: model).staggeredAppear(1)
            BackgroundItemsCard(model: model).staggeredAppear(2)
        }
    }

    private func subtitle(_ count: Int) -> String {
        count == 0 ? "Nothing selected · shows the exact commands first"
                   : "\(count == 1 ? "1 task" : "\(count) tasks") selected · shows the exact commands first"
    }
}
