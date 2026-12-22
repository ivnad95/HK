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
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.block) {
                VStack(alignment: .leading, spacing: Metrics.inset) {
                    Text(style.title).font(TypeScale.page).accessibilityAddTraits(.isHeader)
                    Text(style.claim)
                        .font(TypeScale.lead)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .staggeredAppear(0)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: Metrics.block) {
                        moduleSculpture(style)
                        actions(style)
                            .frame(minWidth: 240, maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: Metrics.gap) {
                        moduleSculpture(style)
                        actions(style)
                    }
                }
                .padding(Metrics.card)
                .glassSurface(cornerRadius: 32)
                .staggeredAppear(1)
            }
            .padding(Metrics.page)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func moduleSculpture(_ style: ModuleStyle) -> some View {
        Group {
            if module == .cleanup && flow?.style == nil {
                ZStack {
                    ForEach(0..<3) { index in
                        let depth = CGFloat(index)
                        RoundedRectangle(cornerRadius: 34, style: .continuous)
                            .fill(LinearGradient(colors: [style.accent.opacity(0.20), Palette.cream.opacity(0.045)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay {
                                RoundedRectangle(cornerRadius: 34, style: .continuous)
                                    .strokeBorder(LinearGradient(colors: [Palette.cream.opacity(0.38), style.accent.opacity(0.12)],
                                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                            }
                            .frame(width: 156, height: 90)
                            .rotationEffect(.degrees(-8))
                            .offset(x: depth * 6 - 6, y: depth * -23 + 24)
                    }
                    IconTile(symbol: style.symbol, accent: style.accent, size: 80, prominent: true)
                        .offset(y: -40)
                }
                .frame(width: 204, height: 204)
            } else {
                OpticalRing(tint: style.accent, side: 204) {
                    IconTile(symbol: style.symbol, accent: style.accent, size: 92, prominent: true)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func actions(_ style: ModuleStyle) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            ForEach(style.features, id: \.text) { feature in
                Label(feature.text, systemImage: feature.symbol)
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let flow, style.isAvailable {
                Label("Scan first. Review before moving files.", systemImage: "checkmark.shield")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    flow.startScan()
                } label: {
                    Label("Start Scan", systemImage: "scope")
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .accessibilityHint("Scanning only reads. Nothing changes until you confirm.")
            }
        }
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
            if target != nil {
                Label("Scan", systemImage: "scope")
            } else {
                HStack(spacing: Metrics.compact) {
                    Image(systemName: "sparkles")
                    Text("Scan")
                }
            }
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
        control(configuration)
    }

    private func control(_ configuration: Configuration) -> some View {
        let shape = Capsule(style: .continuous)
        let accent = Palette.freeAction
        return configuration.label
            .font((compact ? TypeScale.lead : TypeScale.title).weight(.bold))
            .fontDesign(.rounded)
            .padding(.horizontal, compact ? 25 : 34)
            .frame(height: compact ? 45 : 58)
            .foregroundStyle(Palette.onAccent)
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
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(hovering || focused ? 0.85 : 0.45), .white.opacity(0.08)],
                                                  startPoint: .top, endPoint: .bottom),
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var confirmStop = false
    @State private var startedAt = Date()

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
            Text("Read-only scan inside \(Format.path(model.roots.home.path, roots: model.roots)). Some folders may need permission; the result will say so if they are skipped.")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Metrics.pair)
            ProgressView()
                .progressViewStyle(.linear)
                .controlSize(.small)
                .tint(style.accent)
                .frame(maxWidth: 220)
                .padding(.top, Metrics.control)
                .accessibilityHidden(true)
            ScanPathLabel(roots: model.roots) { flow.currentPath }
                .padding(.top, Metrics.control)
            Sampled({ flow.itemsVisited }) { found in
                HStack(spacing: 6) {
                    Circle()
                        .fill(Palette.mint)
                        .overlay(Circle().strokeBorder(Palette.cream.opacity(0.45), lineWidth: 0.75))
                        .frame(width: 6, height: 6)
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
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                Text("Elapsed \(elapsed) s · progress is indeterminate because the total is unknown")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .monospacedDigit()
                    .padding(.top, Metrics.pair)
                    .accessibilityLabel("Elapsed \(elapsed) seconds. Progress is indeterminate.")
            }
            Button("Stop Scan") { confirmStop = true }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityLabel("Stop scan")
                .keyboardShortcut(.cancelAction)
                .padding(.top, Metrics.stateTop)
            Spacer()
        }
        .onAppear { startedAt = Date() }
        .padding(.horizontal, Metrics.stateInset)
        .padding(.top, Metrics.stateInset)
        .padding(.bottom, 96)
        .frame(maxWidth: .infinity)
        .confirmationDialog("Stop scanning?", isPresented: $confirmStop) {
            Button("Stop Scan", role: .destructive) { flow.stopScan() }
            Button("Keep Scanning", role: .cancel) {}
        } message: {
            Text("Nothing has been changed. You can scan again any time.")
        }
    }
}
