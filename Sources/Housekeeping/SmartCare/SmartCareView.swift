import HousekeepingCore
import SwiftUI

/// Smart Care: landing → scanning (one row per part) → results (part and insight cards) →
/// the shared review → confirm → acting → summary with Undo.
struct SmartCareView: View {
    let model: SmartCareModel
    let flow: ModuleFlow
    @Environment(\.reduceMotionEffective) private var reduceMotion

    init(model: SmartCareModel) {
        self.model = model
        flow = model.flow
    }

    var body: some View {
        ZStack {
            switch flow.phase {
            case .landing: SmartCareLanding(model: model, flow: flow).transition(.blurFade)
            case .scanning: SmartCareScanningView(model: model, flow: flow).transition(.blurFade)
            case .results: SmartCareResultsView(model: model, flow: flow).transition(.blurFade)
            case .review: ReviewView(flow: flow).transition(.blurFade)
            case .acting: ActingView(flow: flow).transition(.blurFade)
            case .summary: SummaryView(flow: flow).transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: flow.phase)
        .sheet(item: Binding(get: { flow.pendingTrash.map(PendingTrash.init) },
                             set: { if $0 == nil { flow.pendingTrash = nil } })) { pending in
            ConfirmTrashSheet(flow: flow, items: pending.items)
        }
    }
}

/// System Overview: live intelligence dashboard.
struct SmartCareLanding: View {
    let model: SmartCareModel
    let flow: ModuleFlow

    var body: some View {
        SystemOverviewDashboard(model: model, flow: flow)
    }
}

struct SystemOverviewDashboard: View {
    @State private var showStatus = false
    @Environment(AppModel.self) private var app
    let model: SmartCareModel
    let flow: ModuleFlow

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                HStack {
                    header
                    Spacer()
                    Button { showStatus.toggle() } label: {
                        Label("System status", systemImage: "gauge.with.dots.needle.50percent")
                    }
                    .popover(isPresented: $showStatus) {
                        overviewStatusStrip.frame(width: 760).padding()
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: Metrics.gap) {
                        brandHero.frame(minWidth: 250, idealWidth: 300, maxWidth: 350)
                        VStack(alignment: .leading, spacing: Metrics.gap) {
                            storageCapacityBand
                            quickActions
                        }
                        .frame(minWidth: 380, maxWidth: .infinity)
                    }
                    VStack(spacing: Metrics.gap) {
                        brandHero
                        storageCapacityBand
                        quickActions
                    }
                }
            }
            .padding(.horizontal, Metrics.page)
            .padding(.vertical, Metrics.compact)
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear { app.diskSpace.setVisible(true, consumer: "home-overview") }
        .onDisappear { app.diskSpace.setVisible(false, consumer: "home-overview") }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Metrics.pair) {
            Text("System Overview")
                .font(TypeScale.page)
                .tracking(-0.4)
                .accessibilityAddTraits(.isHeader)
            Text(lastRun)
                .font(TypeScale.caption)
                .foregroundStyle(Palette.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Keep the real bundled identity; the optical glass is rendered natively, not as a screenshot.
    private var brandHero: some View {
        VStack(spacing: Metrics.compact) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Palette.pool.opacity(0.24), .clear], center: .center, startRadius: 8, endRadius: 92))
                    .frame(width: 184, height: 120)
                HomeMacScene3D()
                    .frame(width: 176, height: 110)
            }
            .accessibilityHidden(true)
            Text("Ready to Scan")
                .font(TypeScale.title)
                .foregroundStyle(Palette.cream)
            Text("Find files to review, inspect your Mac and choose what to change.")
                .font(TypeScale.body)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                flow.startScan()
            } label: {
                Label("Scan", systemImage: "waveform.path.ecg")
                    .frame(minWidth: 132)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(model.enabledParts.isEmpty)
            Label("Read-only scan", systemImage: "checkmark.shield")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.mint)
        }
        .padding(Metrics.inner)
        .frame(maxWidth: .infinity)
        .glassSurface(cornerRadius: 24, tint: Palette.pool.opacity(0.12), elevation: .raised)
    }

    private var storageCapacityBand: some View {
        let disk = app.diskSpace.disk
        let total = max(1, disk?.total ?? 1)
        let free = min(total, max(0, disk?.available ?? 0))
        let used = total - free
        let ratio = Double(used) / Double(total)

        return VStack(alignment: .leading, spacing: Metrics.compact) {
            HStack {
                Label("Mac Storage", systemImage: "internaldrive")
                    .font(TypeScale.title)
                Spacer()
                if let disk {
                    Text("\(ByteCountFormatter.string(fromByteCount: disk.available, countStyle: .file)) free of \(ByteCountFormatter.string(fromByteCount: disk.total, countStyle: .file))")
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                } else {
                    Text("Measuring storage…")
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.tertiary)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(disk == nil ? Palette.cream.opacity(0.08) : Palette.mint.opacity(0.48))
                    Capsule()
                        .fill(LinearGradient(colors: [Palette.freeAction, Palette.auroraWarm], startPoint: .leading, endPoint: .trailing))
                        .frame(width: disk == nil ? 0 : geo.size.width * ratio)
                }
            }
            .frame(height: 16)
            if disk != nil {
                HStack {
                    Text("\(Format.bytes(used)) used")
                    Spacer()
                    Text("\(Int((ratio * 100).rounded()))% used")
                }
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
                .monospacedDigit()
            }
        }
        .padding(Metrics.card)
        .glassSurface(cornerRadius: Metrics.cardRadius)
    }

    // Use observed data rather than the illustrative health and memory scores in the reference.
    private var overviewStatusStrip: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.control) {
                scanStatus
                diskStatus
            }
            VStack(spacing: Metrics.control) {
                scanStatus
                diskStatus
            }
        }
    }

    private var scanStatus: some View {
        statusPill(symbol: "clock.arrow.circlepath", label: "Last Scan", value: lastRun)
            .padding(Metrics.inner).glassSurface(cornerRadius: 20, tint: Palette.auroraWarm.opacity(0.10))
    }

    private var diskStatus: some View {
        statusPill(symbol: "internaldrive", label: "Available Storage", value: app.diskSpace.freeText ?? "Reading…")
            .padding(Metrics.inner).glassSurface(cornerRadius: 20, tint: Palette.mint.opacity(0.10))
    }

    private func statusPill(symbol: String, label: String, value: String) -> some View {
        HStack(spacing: Metrics.inset) {
            Image(systemName: symbol).foregroundStyle(Palette.freeAction)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                Text(value).font(TypeScale.label).foregroundStyle(Palette.cream)
            }
            Spacer(minLength: 0)
        }
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: Metrics.compact) {
            Text("Quick Actions")
                .font(TypeScale.title)
                .foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: Metrics.compact),
                GridItem(.flexible(), spacing: Metrics.compact)
            ], spacing: Metrics.compact) {
                diagnosticCard(title: "Reclaim Storage", detail: "Review caches, logs and temporary files.",
                               symbol: "trash", accent: Palette.freeAction) { jump(to: .cleanup) }
                diagnosticCard(title: "Performance", detail: "Inspect resources and maintenance tasks.",
                               symbol: "waveform.path.ecg", accent: Palette.mint) { jump(to: .performance) }
                diagnosticCard(title: "Privacy & Integrity", detail: "Review privacy traces and permissions.",
                               symbol: "shield.lefthalf.filled", accent: Palette.auroraWarm) { jump(to: .protection) }
                diagnosticCard(title: "Manage Apps", detail: "Inspect installed apps and leftovers.",
                               symbol: "square.grid.2x2", accent: Palette.auroraWarm) { jump(to: .applications) }
            }
        }
    }

    private func diagnosticCard(
        title: String,
        detail: String,
        symbol: String,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Metrics.compact) {
                IconTile(symbol: symbol, accent: accent, size: 42, prominent: true)
                Text(title).font(TypeScale.bodyStrong).foregroundStyle(Palette.cream)
                Text(detail)
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Metrics.control)
            .frame(minHeight: 96, alignment: .topLeading)
            .glassSurface(cornerRadius: 20, tint: accent.opacity(0.18))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Palette.cream.opacity(0.36), accent.opacity(0.12)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
    }

    private func jump(to module: ModuleID) {
        app.seenModules.insert(module)
        app.navigate(to: .module(module))
    }

    private var lastRun: String {
        guard let date = app.settings.lastSmartCare else { return "Hasn't run yet" }
        return "Last run " + date.formatted(.relative(presentation: .named))
    }
}

/// One enabled part as a pill.
struct PartChip: View {
    let part: SmartCarePart

    var body: some View {
        HStack(spacing: Metrics.inset) {
            Image(systemName: part.symbol).foregroundStyle(part.accent)
            Text(part.title).foregroundStyle(Palette.cream.opacity(0.86))
        }
        .font(TypeScale.label)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 11)
        .padding(.vertical, Metrics.inset)
        .background(Capsule().fill(Palette.cream.opacity(0.07)))
        .overlay(Capsule().strokeBorder(Palette.cream.opacity(0.09), lineWidth: 0.75))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Checks \(part.title)")
    }
}
