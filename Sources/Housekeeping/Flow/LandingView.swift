import HousekeepingCore
import SwiftUI

/// Routes a module's flow phase to its screen.
struct ModuleFlowView: View {
    @Bindable var flow: ModuleFlow
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ZStack {
            switch flow.phase {
            case .landing: LandingView(module: flow.module, flow: flow).transition(.blurFade)
            case .scanning: ScanningView(flow: flow).transition(.blurFade)
            case .results: ResultsView(flow: flow).transition(.blurFade)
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

struct PendingTrash: Identifiable {
    let items: [ScanItem]
    var id: Int { items.count }
}

/// A compact hero: layered icon tiles, the module's name and one-line claim, its features as small pills, Scan.
struct LandingView: View {
    let module: ModuleID
    let flow: ModuleFlow?

    var body: some View {
        let style = flow?.style ?? ModuleStyle.of(module)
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
            FeaturePills(pills: ModuleStyle.pills(of: module), accent: style.accent)
                .padding(.top, Metrics.card)
                .staggeredAppear(2)
            if let flow, style.isAvailable {
                ScanButton { flow.startScan() }
                    .padding(.top, 40) // tuned: room above the button, not the state inset
                    .staggeredAppear(3)
            } else {
                Text("Arrives in a later update")
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.tertiary)
                    .padding(.top, 32) // tuned
            }
            Spacer(minLength: 16)
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, Metrics.block) // the spacers centre it; less padding leaves room for the access card
        .frame(maxWidth: .infinity)
    }
}

/// Features as small quiet pills; two rows when one doesn't fit.
private struct FeaturePills: View {
    let pills: [(symbol: String, text: String)]
    let accent: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(pills[...])
            VStack(spacing: Metrics.compact) {
                row(pills.prefix((pills.count + 1) / 2))
                row(pills.suffix(pills.count / 2))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ items: ArraySlice<(symbol: String, text: String)>) -> some View {
        HStack(spacing: Metrics.compact) {
            ForEach(Array(items), id: \.text) { pill in
                HStack(spacing: Metrics.inset) {
                    Image(systemName: pill.symbol).foregroundStyle(accent).accessibilityHidden(true)
                    Text(pill.text).foregroundStyle(Palette.cream.opacity(0.86))
                }
                .font(TypeScale.label)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 11)
                .padding(.vertical, Metrics.inset)
                .background(Capsule().fill(Palette.cream.opacity(0.07)))
                .overlay(Capsule().strokeBorder(Palette.cream.opacity(0.09), lineWidth: 0.75))
            }
        }
    }
}

/// The module's symbol as a squircle tile (the circle badge before design v2). Kept for the modules' own landings.
struct ModuleBadge: View {
    let style: ModuleStyle
    let size: CGFloat
    var body: some View {
        IconTile(symbol: style.symbol, accent: style.accent, size: size, prominent: true)
    }
}

/// Shared Scan action. Space Lens uses the compact capsule in its persistent footer.
struct ScanButton: View {
    var target: String? = nil
    let action: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Button {
            Haptic.beat()
            action()
        } label: {
            if target != nil { Label("Scan", systemImage: "scope") } else { Text("Scan") }
        }
        .buttonStyle(ScanButtonStyle(compact: target != nil, hovering: hovering, focused: focused))
        .onHover { hovering = $0 }
        .focused($focused)
        .keyboardShortcut(.defaultAction)
        .accessibilityLabel(target.map { "Scan \($0)" } ?? "Start scan")
        .accessibilityHint("Scanning only reads. Nothing changes until you confirm.")
    }
}

private struct ScanButtonStyle: ButtonStyle {
    let compact: Bool
    let hovering: Bool
    let focused: Bool
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        if compact {
            control(configuration, in: Capsule())
        } else {
            control(configuration, in: Circle())
        }
    }

    private func control<S: InsettableShape>(_ configuration: Configuration, in shape: S) -> some View {
        let accent = Palette.freeAction
        return configuration.label
            .font((compact ? TypeScale.lead : TypeScale.title).weight(.bold))
            .fontDesign(.rounded)
            .padding(.horizontal, compact ? 25 : 0)
            .frame(width: compact ? nil : 108, height: compact ? 45 : 108)
            .foregroundStyle(Palette.cream)
            .modifier(GlassSurface(shape: shape, tint: accent.opacity(0.96), interactive: false, elevation: nil))
            .overlay {
                if !reduceMotion && !reduceTransparency {
                    GeometryReader { proxy in
                        LinearGradient(colors: [.clear, .white.opacity(0.24), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: proxy.size.width * 0.55, height: proxy.size.height * 1.7)
                            .rotationEffect(.degrees(24))
                            .offset(x: hovering ? proxy.size.width * 1.35 : -proxy.size.width * 0.9,
                                    y: -proxy.size.height * 0.35)
                            .animation(hovering ? Motion.scanSheen : nil, value: hovering)
                    }
                    .clipShape(shape)
                    .allowsHitTesting(false)
                }
            }
            .overlay {
                shape.strokeBorder(Palette.cream.opacity(hovering || focused ? 0.72 : 0.30),
                                   lineWidth: focused ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .brightness(configuration.isPressed && reduceMotion ? -0.09 : hovering ? 0.045 : 0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : Motion.scanPress, value: configuration.isPressed)
            .contentShape(shape)
    }
}

/// Live scan status with a sampled path and item count.
struct ScanningView: View {
    let flow: ModuleFlow
    @Environment(AppModel.self) private var model
    @State private var confirmStop = false

    /// The live count and path are read by `Sampled` views (4 Hz and ~8 Hz), never here: this body doesn't run per
    /// `itemsVisited` write (M26 P23).
    var body: some View {
        let style = flow.style ?? ModuleStyle.of(flow.module)
        VStack(spacing: 0) {
            Spacer()
            WorkingHero(symbol: style.symbol, tint: style.accent)
            Text("Scanning…")
                .font(TypeScale.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 30) // tuned
            ScanPathLabel(roots: model.roots) { flow.currentPath }
                .padding(.top, Metrics.control)
            Sampled({ flow.itemsVisited }) { found in
                HStack(spacing: 6) {
                    Circle()
                        .fill(Palette.mint)
                        .frame(width: 5, height: 5)
                        .shadow(color: Palette.mint.opacity(0.85), radius: 3)
                    Text("\(found.formatted()) items checked")
                        .font(TypeScale.micro)
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .rollingNumber(Double(found))
                        .foregroundStyle(Palette.cream)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Palette.mint.opacity(0.12)))
                .overlay(Capsule().strokeBorder(Palette.mint.opacity(0.25), lineWidth: 0.75))
            }
            .padding(.top, Metrics.inner)
            Button("Stop") { confirmStop = true }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityLabel("Stop scan")
                .keyboardShortcut(.cancelAction)
                .padding(.top, Metrics.stateTop)
            Spacer()
        }
        .padding(Metrics.stateInset)
        .frame(maxWidth: .infinity)
        .confirmationDialog("Stop scanning?", isPresented: $confirmStop) {
            Button("Stop Scan", role: .destructive) { flow.stopScan() }
            Button("Keep Scanning", role: .cancel) {}
        } message: {
            Text("Nothing has been changed. You can scan again any time.")
        }
    }
}
