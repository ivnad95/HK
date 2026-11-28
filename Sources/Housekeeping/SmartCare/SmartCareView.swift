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

/// A compact hero, the enabled parts as small pills, a link to Settings › Scanning, and the Scan button.
struct SmartCareLanding: View {
    @Environment(AppModel.self) private var app
    let model: SmartCareModel
    let flow: ModuleFlow

    var body: some View {
        let style = ModuleStyle.of(.smartCare)
        let parts = model.enabledParts
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            HeroTileFan(symbol: style.symbol, behind: style.features.map(\.symbol), accent: style.accent)
                .staggeredAppear(0)
            VStack(spacing: Metrics.inset) {
                Text(style.title).font(TypeScale.page).accessibilityAddTraits(.isHeader)
                Text(style.claim)
                    .font(TypeScale.lead)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, Metrics.stateTop)
            .staggeredAppear(1)
            VStack(spacing: Metrics.control) {
                if parts.isEmpty {
                    Label("Nothing is turned on, so there's nothing to check.", systemImage: "slash.circle")
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                } else {
                    SectionCaption("Checks")
                    PartPills(parts: parts)
                }
                Button { app.showSettings("scanning") } label: {
                    Label("Choose what's checked in Settings › Scanning", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(LinkButtonStyle())
                .font(TypeScale.caption.weight(.medium))
                .padding(.top, Metrics.pair)
            }
            .padding(.top, 22) // tuned
            .staggeredAppear(2)
            if !parts.isEmpty {
                ScanButton { flow.startScan() }
                    .padding(.top, 36) // tuned
                    .staggeredAppear(3)
            }
            Text(lastRun)
                .font(TypeScale.caption)
                .foregroundStyle(Palette.tertiary)
                .padding(.top, Metrics.card)
            Spacer(minLength: 16)
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, Metrics.block)
        .frame(maxWidth: .infinity)
    }

    private var lastRun: String {
        guard let date = app.settings.lastSmartCare else { return "Hasn't run yet" }
        return "Last run " + date.formatted(.relative(presentation: .named))
    }
}

/// The enabled parts as small quiet pills, each symbol in the accent of the module it borrows its scan from.
/// Two rows when one doesn't fit.
private struct PartPills: View {
    let parts: [SmartCarePart]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(parts[...])
            VStack(spacing: Metrics.compact) {
                row(parts.prefix((parts.count + 1) / 2))
                row(parts.suffix(parts.count / 2))
            }
        }
    }

    private func row(_ items: ArraySlice<SmartCarePart>) -> some View {
        HStack(spacing: Metrics.compact) {
            ForEach(Array(items), id: \.self) { PartChip(part: $0) }
        }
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
