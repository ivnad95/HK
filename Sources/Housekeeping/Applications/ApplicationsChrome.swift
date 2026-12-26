import HousekeepingCore
import SwiftUI

/// Small visual pieces shared by the Applications screens (tab capsule, working tile, compact hero, header search,
/// empty state). Prefixed `Apps…` so they never collide with other modules' helpers.

extension ApplicationsModel.Tab {
    var symbol: String {
        switch self {
        case .uninstaller: "trash.square"
        case .updates: "arrow.down.app"
        case .leftovers: "puzzlepiece.extension"
        }
    }
}

/// Uninstaller / Updates / Leftovers: one glass capsule; the tinted selection capsule glides to the chosen tab
/// (`matchedGeometryEffect`). On macOS 26 the selection is a tinted glass capsule in its own `GlassEffectContainer`
/// and morphs between tabs instead (`glassEffectID`, M26 D6/D10); the bar around it is then a quiet fill, since glass
/// never sits on glass.
struct AppsSectionTabs: View {
    @Binding var tab: ApplicationsModel.Tab
    @Namespace private var highlight
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        GlassGroup(spacing: Metrics.pair) {
            HStack(spacing: Metrics.pair) {
                ForEach(ApplicationsModel.Tab.allCases) { item in
                    AppsTabButton(item: item, selected: item == tab, highlight: highlight) {
                        Motion.perform(reduceMotion, Motion.snappy) { tab = item }
                    }
                }
            }
        }
        .padding(3)
        .background {
            // A hairline only: a fill lightened the right end over the backdrop glow below 4.5:1 for the labels.
            if GlassSupport.isLiquid { Capsule().strokeBorder(Palette.hairline, lineWidth: 1) }
        }
        .modifier(AppsTabsBar())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Section")
    }
}

/// The glass bar on macOS 14–25; nothing on 26, where the selection itself is the glass.
private struct AppsTabsBar: ViewModifier {
    func body(content: Content) -> some View {
        if GlassSupport.isLiquid { content } else { content.glassCapsule() }
    }
}

private struct AppsTabButton: View {
    let item: ApplicationsModel.Tab
    let selected: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let accent = ModuleStyle.of(.applications).accent
        Button(action: action) {
            HStack(spacing: Metrics.inset) {
                Image(systemName: item.symbol)
                    .font(TypeScale.label.weight(.semibold))
                    .foregroundStyle(selected ? accent : Palette.tertiary)
                    .symbolEffect(.bounce, value: !reduceMotion && selected)
                Text(item.rawValue)
                    .font(selected ? TypeScale.bodyStrong : TypeScale.bodyEmphasis)
                    .foregroundStyle(selected ? Palette.cream : Palette.secondary)
            }
            .padding(.horizontal, Metrics.gap)
            .padding(.vertical, 7)
            .background {
                let capsule = Capsule(style: .continuous)
                if selected, !GlassSupport.isLiquid {
                    selection(capsule, accent: accent)
                } else if hovering, !selected {
                    capsule.fill(Palette.hover)
                }
            }
            .tabGlass(selected: selected, accent: accent, id: "apps.tab", in: highlight)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if reduceMotion { hovering = inside } else { withAnimation(Motion.quick) { hovering = inside } }
        }
        .accessibilityLabel(item.rawValue)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// The selected tab's capsule on macOS 14–25: a tinted fill that glides between tabs.
    private func selection(_ capsule: Capsule, accent: Color) -> some View {
        let fill = LinearGradient(colors: [accent.opacity(0.28), accent.opacity(0.11)], startPoint: .top, endPoint: .bottom)
        return capsule.fill(fill)
                .overlay(capsule.strokeBorder(LinearGradient(colors: [accent.opacity(0.50), accent.opacity(0.08)],
                                                             startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
                .matchedGeometryEffect(id: "apps.tab", in: highlight)
    }
}


/// A compact hero (design v2 landing): the lead tile with two quieter tiles fanned out behind it, a title, a one-line
/// claim, small pills, then one action.
struct AppsHero<Action: View>: View {
    let symbol: String
    var behind: [String] = []
    var tileSize: CGFloat = 92
    let title: String
    var titleFont: Font = TypeScale.page
    let claim: String
    var pills: [(symbol: String, text: String)] = []
    @ViewBuilder let action: () -> Action

    var body: some View {
        let accent = ModuleStyle.of(.applications).accent
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 40, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.19), Palette.cream.opacity(0.035), accent.opacity(0.07)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        RoundedRectangle(cornerRadius: 40, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [Palette.cream.opacity(0.36), accent.opacity(0.10)],
                                                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    }
                    .shadow(color: accent.opacity(0.12), radius: 18, x: 0, y: 12)
                    .frame(width: tileSize * 2.8, height: tileSize * 1.7)
                    .rotationEffect(.degrees(-5))
                    .accessibilityHidden(true)
                HeroTileFan(symbol: symbol, behind: behind, accent: accent, size: tileSize)
            }
            .padding(.vertical, Metrics.control)
            .staggeredAppear(0)
            VStack(spacing: Metrics.inset) {
                Text(title).font(titleFont).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text(claim)
                    .font(TypeScale.lead)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            }
            .padding(.top, tileSize > 80 ? 26 : 22)
            .staggeredAppear(1)
            if !pills.isEmpty {
                AppsPills(pills: pills, accent: accent)
                    .padding(.top, Metrics.card)
                    .staggeredAppear(2)
            }
            action()
                .staggeredAppear(3)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Features as small quiet pills; two rows when one doesn't fit.
private struct AppsPills: View {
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
                    Text(pill.text).foregroundStyle(Palette.cream.opacity(0.86)).monospacedDigit()
                }
                .font(TypeScale.label)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 11)
                .padding(.vertical, Metrics.inset)
                .background(Capsule().fill(LinearGradient(colors: [accent.opacity(0.13), Palette.cream.opacity(0.04)],
                                                               startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(Capsule().strokeBorder(Palette.cream.opacity(0.15), lineWidth: 0.75))
            }
        }
    }
}

/// A floating glass search field for a page header.
struct AppsHeaderSearch: View {
    let prompt: String
    @Binding var text: String
    var width: CGFloat = 160

    var body: some View {
        HStack(spacing: Metrics.inset) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.tertiary).accessibilityHidden(true)
            // The placeholder is drawn here in an explicit colour: the field's own placeholder came out dark and
            // unreadable on this glass while the field had focus (it's the window's first text field).
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .frame(width: width)
                .overlay(alignment: .leading) {
                    if text.isEmpty {
                        Text(prompt).foregroundStyle(Palette.tertiary).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").contentShape(Rectangle().inset(by: -5)) // ~24 pt target (M22 HT-3)
                }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.tertiary)
                    .accessibilityLabel("Clear search")
            }
        }
        .font(TypeScale.body)
        .padding(.horizontal, Metrics.inner)
        .padding(.vertical, Metrics.compact)
        .glassCapsule()
    }
}

/// An empty list or report: a squircle tile, a title, the plain count ("0 apps") and one line of help.
struct AppsEmptyState: View {
    let symbol: String
    let tint: Color
    let title: String
    var count: String?
    var message = ""

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            IconTile(symbol: symbol, accent: tint, size: 56, prominent: true)
            Text(title)
                .font(TypeScale.title)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Metrics.section)
            VStack(spacing: Metrics.compact) {
                if let count { Badge(text: count) }
                if !message.isEmpty {
                    Text(message)
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 420)
                }
            }
            .padding(.top, Metrics.compact)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Metrics.page)
    }
}

/// A column's quiet small-caps heading, inset to line up with the rows below it.
struct AppsColumnCaption: View {
    let text: String
    var first = false

    var body: some View {
        SectionCaption(text)
            .padding(.leading, Metrics.control)
            .padding(.top, first ? 6 : 14)
            .padding(.bottom, Metrics.inset)
    }
}
