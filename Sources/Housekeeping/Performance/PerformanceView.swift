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
            maintenanceOverview(selected: count)
            MaintenanceSection(model: model)
            LoginItemsCard(model: model).staggeredAppear(1)
            BackgroundItemsCard(model: model).staggeredAppear(2)
        }
    }

    private func maintenanceOverview(selected: Int) -> some View {
        let accent = ModuleStyle.of(.performance).accent
        let flagged = model.launchItems.filter(\.isFlagged).count
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.block) {
                overviewMetric("Tasks selected", value: selected, symbol: "checklist", accent: accent)
                overviewMetric("Background items", value: model.launchItems.count, symbol: "power", accent: accent)
                overviewMetric("Flagged for review", value: flagged, symbol: "exclamationmark.shield",
                               accent: flagged > 0 ? Palette.warning : Palette.mint)
            }
            VStack(alignment: .leading, spacing: Metrics.control) {
                overviewMetric("Tasks selected", value: selected, symbol: "checklist", accent: accent)
                overviewMetric("Background items", value: model.launchItems.count, symbol: "power", accent: accent)
                overviewMetric("Flagged for review", value: flagged, symbol: "exclamationmark.shield",
                               accent: flagged > 0 ? Palette.warning : Palette.mint)
            }
        }
        .padding(Metrics.inner)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            shape.fill(LinearGradient(colors: [accent.opacity(0.16), Palette.cream.opacity(0.035)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(Palette.cream.opacity(0.19), lineWidth: 0.75))
        }
    }

    private func overviewMetric(_ title: String, value: Int, symbol: String, accent: Color) -> some View {
        HStack(spacing: Metrics.control) {
            IconTile(symbol: symbol, accent: accent, size: 38).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text(title).font(TypeScale.caption).foregroundStyle(Palette.secondary)
                Text(String(value)).font(TypeScale.title).monospacedDigit()
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func subtitle(_ count: Int) -> String {
        count == 0 ? "Nothing selected · shows the exact commands first"
                   : "\(count == 1 ? "1 task" : "\(count) tasks") selected · shows the exact commands first"
    }
}
