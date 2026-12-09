import HousekeepingCore
import SwiftUI

/// Root view of the Protection module.
struct ProtectionView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: ProtectionModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ZStack {
            switch model.phase {
            case .landing:
                M5Landing(module: .protection) { model.scan() }
                    .transition(.blurFade)
            case .scanning:
                M5Scanning(module: .protection, path: model.currentPath).transition(.blurFade)
            case .results:
                ProtectionResultsView(model: model).transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: model.phase)
        .onAppear {
            // The sidebar badge follows every new report, also when one arrives while another module is open.
            let app = app
            model.onBadgeChange = { [weak app] badge in app?.moduleBadges[.protection] = badge }
        }
    }
}

/// One page: Full Disk Access and result banners, then a card per section. Move to Trash (traces and recent items)
/// is the page's one primary action, in the header; Wi-Fi removal and the Privacy Settings link sit in their cards.
private struct ProtectionResultsView: View {
    @Bindable var model: ProtectionModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let report = model.report
        let count = model.selectionCount
        // One banner for the page; a section with nothing listed carries the link in its own empty state instead.
        let needsFDA = report?.browsers.contains(where: \.needsFullDiskAccess) == true
            || (report?.recentItems.needsFullDiskAccess == true && report?.recentItems.lists.isEmpty == false)
            || (report?.permissions.needsFullDiskAccess == true && report?.permissions.apps.isEmpty == false)
        M5ResultsPage(module: .protection, subtitle: subtitle(count), section: model.section,
                      scannedSeconds: report.map { $0.finishedAt.timeIntervalSince($0.startedAt) },
                      onScanAgain: { model.scan() }) {
            Button { model.requestTrash() } label: {
                if model.working.contains(.trash) { WorkingLabel("Moving…", tint: Palette.cream) } else { Text("Move to \(TrashWording.name)…") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(count == 0 || model.isWorking)
            .help("Goes to the \(TrashWording.name), with Undo")
            .accessibilityHint(count == 0 ? "Select items first" : "Asks for confirmation before moving anything")
        } content: {
            if needsFDA { PermissionBanner() }
            ProtectionMessageBanner(model: model)
            reviewSummary(count: count)
            BrowserPrivacyCard(model: model).staggeredAppear(0)
            RecentItemsCard(model: model).staggeredAppear(1)
            WiFiCard(model: model).staggeredAppear(2)
            PermissionsCard(model: model).staggeredAppear(3)
        }
        .animation(reduceMotion ? nil : Motion.spring, value: model.message)
        .animation(reduceMotion ? nil : Motion.snappy, value: model.working)
        .sheet(item: Binding(get: { model.pendingTrash.map(PlanBox.init) }, set: { if $0 == nil { model.pendingTrash = nil } })) { _ in
            PrivacyConfirmSheet(model: model)
        }
    }

    private func reviewSummary(count: Int) -> some View {
        HStack(alignment: .center, spacing: Metrics.inner) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: [Palette.mint.opacity(0.24), Palette.cream.opacity(0.04)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Palette.cream.opacity(0.25), lineWidth: 0.75))
                Image(systemName: "lock.shield")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(Palette.cream)
            }
            .frame(width: 72, height: 72)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text("Privacy review").font(TypeScale.headline).accessibilityAddTraits(.isHeader)
                Text(count == 0 ? "Choose items to review before taking action." : "Review your selection before moving anything.")
                    .font(TypeScale.caption).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Removal is reversible where the \(TrashWording.name) supports it.")
                    .font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Metrics.inset)
            VStack(alignment: .trailing, spacing: Metrics.pair) {
                Text(Format.bytes(model.selectionBytes)).font(TypeScale.headline).monospacedDigit()
                Text(Format.items(count) + " selected").font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(Metrics.inner)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            shape.fill(LinearGradient(colors: [Palette.mint.opacity(0.12), Palette.cream.opacity(0.035)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(Palette.cream.opacity(0.16), lineWidth: 0.75))
        }
    }

    private func subtitle(_ count: Int) -> String {
        count == 0 ? "Nothing selected · goes to the \(TrashWording.name), with Undo"
                   : "\(Format.items(count)) selected · \(Format.bytes(model.selectionBytes)) · goes to the \(TrashWording.name), with Undo"
    }
}

private struct PlanBox: Identifiable {
    let plan: PrivacyCleaner.Plan
    var id: Int { 0 }
}
