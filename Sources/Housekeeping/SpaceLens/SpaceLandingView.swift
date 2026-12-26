import AppKit
import HousekeepingCore
import SwiftUI

/// Landing page and target picker: a compact hero, then home, the startup disk, other volumes, or a chosen
/// folder as cards. The page scrolls (many volumes, a small window, the Full Disk Access card) and the Scan action
/// stays pinned at the bottom in a glass bar. Double-clicking a target scans it straight away.
struct SpaceLandingView: View {
    @Bindable var model: SpaceLensModel
    @Namespace private var selectionRing
    @State private var visibleHeight: CGFloat = 0
    @State private var barHeight: CGFloat = 0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    /// Space under the Scan bar.
    private static let barBottom = Metrics.compact

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, Metrics.stateInset)
                .padding(.vertical, Metrics.inner)
                .frame(maxWidth: .infinity, minHeight: visibleHeight)
        }
        .scrollIndicators(.automatic)
        .onGeometryChange(for: CGFloat.self) { $0.size.height - $0.safeAreaInsets.bottom } action: { visibleHeight = $0 }
        // Cards scrolling under the bar fade out behind its glass instead of peeking out below it.
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: max(0, barHeight - Self.barBottom))
                Color.clear.frame(height: Self.barBottom)
            }
            .ignoresSafeArea()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ScanBar(model: model)
                .frame(maxWidth: 760)
                .padding(.horizontal, Metrics.stateInset)
                .padding(.top, Metrics.compact)
                .padding(.bottom, Self.barBottom)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
                .staggeredAppear(2)
        }
        .animation(reduceMotion ? nil : Motion.spring, value: model.targetError)
        .onAppear { model.refreshTargets() } // a drive plugged in since launch is offered (M22 D16)
    }

    private var content: some View {
        let style = ModuleStyle.of(.spaceLens)
        let targets = cardTargets
        // On a short window the hero gives its room to the targets.
        let compact = visibleHeight > 0 && visibleHeight < 560
        return VStack(spacing: 0) {
            HeroTileFan(symbol: style.symbol, behind: ["internaldrive", "folder"], accent: style.accent,
                        size: compact ? 60 : 84)
                .staggeredAppear(0)
            VStack(spacing: Metrics.inset) {
                Text(style.title).font(compact ? TypeScale.title : TypeScale.page).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text(style.claim)
                    .font(compact ? TypeScale.body : TypeScale.lead)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, compact ? Metrics.control : 22) // tuned
            .staggeredAppear(1)
            VStack(alignment: .leading, spacing: Metrics.control) {
                SectionCaption("Choose what to map")
                    .padding(.leading, Metrics.tight)
                    .staggeredAppear(2)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 250), spacing: Metrics.gap)],
                          spacing: Metrics.gap) {
                    ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                        TargetCard(target: target, selected: target.id == model.target.id, ring: selectionRing,
                                   scan: { model.startScan(target) }) {
                            if PointerClicks.current >= 2 {
                                model.startScan(target)
                                return
                            }
                            Motion.perform(reduceMotion, Motion.snappy) {
                                model.target = target
                                model.targetError = nil
                            }
                        }
                        .staggeredAppear(3 + index)
                    }
                    ChooseFolderCard { model.chooseFolder() }
                        .staggeredAppear(3 + targets.count)
                }
                // M26 P25: the volumes are listed after launch (and a drive may come or go): they ease in.
                .animation(reduceMotion ? nil : Motion.spring, value: model.targets)
            }
            .frame(maxWidth: 780)
            .padding(.top, compact ? Metrics.inner : Metrics.section) // tuned
            if let error = model.targetError {
                Label {
                    Text(error).foregroundStyle(Palette.cream) // cream passes on the tinted glass (M22 CT-5)
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.warning)
                }
                    .font(TypeScale.body)
                    .padding(.horizontal, Metrics.gap)
                    .padding(.vertical, 7)
                    .glassCapsule(tint: Palette.warning.opacity(0.14))
                    .padding(.top, Metrics.gap)
                    .transition(.blurFade)
            }
        }
    }

    /// The fixed targets plus the chosen folder, if any.
    private var cardTargets: [SpaceTarget] {
        model.target.kind == .folder ? model.targets + [model.target] : model.targets
    }
}

/// Pinned under the target cards: what will be scanned, the read-only promise, and Scan (Return).
private struct ScanBar: View {
    let model: SpaceLensModel
    @Environment(AppModel.self) private var app
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let target = model.target
        HStack(spacing: Metrics.gap) {
            IconTile(symbol: TargetSymbol.of(target.kind), accent: LensColors.accent, size: 36)
                .id(target.kind)
                .transition(.blurFade)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text(target.name)
                    .font(TypeScale.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .id(target.id)
                    .transition(.blurFade)
                Text("Scanning only reads. Nothing changes until you review and confirm.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 12)
            ScanButton(target: target.name) { model.startScan() }
        }
        .padding(.leading, Metrics.inner)
        .padding(.trailing, Metrics.control)
        .padding(.vertical, Metrics.control)
        .glassSurface(cornerRadius: Metrics.cardRadius)
        .animation(reduceMotion ? nil : Motion.snappy, value: target.id)
        .accessibilityElement(children: .contain)
    }
}

/// The SF Symbol for a scan target.
enum TargetSymbol {
    static func of(_ kind: SpaceTarget.Kind) -> String {
        switch kind {
        case .home: "house"
        case .startupDisk: "internaldrive"
        case .volume: "externaldrive"
        case .folder: "folder"
        }
    }
}

/// How many clicks the current mouse event carries (1 for keyboard and VoiceOver activation).
enum PointerClicks {
    @MainActor static var current: Int {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown else { return 1 }
        return event.clickCount
    }
}

/// The target cards' corner: between `Metrics.glassRadius` and `Metrics.cardRadius`.
private let targetCardRadius: CGFloat = 20 // tuned

private struct TargetCard: View {
    let target: SpaceTarget
    let selected: Bool
    let ring: Namespace.ID
    let scan: () -> Void
    let action: () -> Void
    @State private var usage: VolumeUsage?
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: Metrics.inner) {
                    IconTile(symbol: symbol, accent: LensColors.accent, size: 36, prominent: selected)
                    VStack(alignment: .leading, spacing: Metrics.pair) {
                        Text(target.name).font(TypeScale.headline).lineLimit(1)
                        Text(subtitle)
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.tertiary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(TypeScale.lead)
                        .foregroundStyle(selected ? Palette.amber : Palette.tertiary)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: selected)
                        .symbolEffectsRemoved(reduceMotion)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 12)
                if target.kind == .startupDisk || target.kind == .volume, let usage {
                    UsageMiniBar(usage: usage)
                        .transition(.opacity)
                }
            }
            .padding(Metrics.section)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .glassSurface(cornerRadius: targetCardRadius, tint: selected ? LensColors.accent.opacity(0.12) : nil, interactive: true)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: targetCardRadius, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [LensColors.accent.opacity(0.9), LensColors.accent.opacity(0.35)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1.25)
                        .elevated(.rest, tint: LensColors.accent) // the ring's glow, from the depth ramp (M26 D1)
                        .matchedGeometryEffect(id: "target.ring", in: ring)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: targetCardRadius, style: .continuous))
            .cardHover(LensColors.accent, cornerRadius: targetCardRadius)
        }
        .buttonStyle(.plain)
        .help("Double-click to scan \(target.name)")
        .accessibilityLabel("\(target.name), \(subtitle)")
        .accessibilityAction(named: "Scan") { scan() }
        .accessibilityValue(usage.map { "\(Format.bytes($0.available)) free of \(Format.bytes($0.total))" } ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: target.id) {
            guard target.kind == .startupDisk || target.kind == .volume else { return }
            let url = target.url
            usage = await runBlocking { VolumeUsage.of(url) }
        }
    }

    private var symbol: String { TargetSymbol.of(target.kind) }

    private var subtitle: String {
        switch target.kind {
        case .home: "Your home folder"
        case .startupDisk: "System folders are view-only"
        case .volume: "Volume · \(target.url.path)"
        case .folder: target.url.path
        }
    }
}

private struct ChooseFolderCard: View {
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: targetCardRadius, style: .continuous)
        Button(action: action) {
            HStack(alignment: .top, spacing: Metrics.inner) {
                IconTile(symbol: "folder.badge.plus", accent: IconTile.neutral, size: 36)
                VStack(alignment: .leading, spacing: Metrics.pair) {
                    Text("Choose Folder…").font(TypeScale.headline)
                    Text("Map any folder you pick")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.tertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(Metrics.section)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .glassSurface(cornerRadius: targetCardRadius, interactive: true)
            // A dashed rim: this card adds a target rather than being one.
            .overlay(shape.strokeBorder(Palette.cream.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .allowsHitTesting(false))
            .contentShape(shape)
            .cardHover(Palette.cream, cornerRadius: targetCardRadius)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose a folder to map")
    }
}

/// A thin used/free bar for a volume card (a quiet track inside the glass card).
struct UsageMiniBar: View {
    let usage: VolumeUsage

    var body: some View {
        let fraction = usage.total > 0 ? Double(usage.used) / Double(usage.total) : 0
        VStack(alignment: .leading, spacing: Metrics.inset) {
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.cream.opacity(0.10))
                LensSizeBar(fraction: fraction, color: LensColors.accent, height: 4)
            }
            .frame(height: 4)
            Text("\(Format.bytes(usage.available)) free of \(Format.bytes(usage.total))")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
