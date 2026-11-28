import SwiftUI

/// What a `StatTile` shows as its big number.
enum StatValue: Equatable {
    /// Counts up on appear and rolls to new values.
    case bytes(Int64)
    case count(Int, unit: String)
    case text(String)
}

/// A results card: a lit squircle icon tile, the title, a big rounded value with its unit set lighter, one detail
/// line, a hairline, then an optional footer (at most one chip and one action, on one baseline). A faint wash of
/// the module accent lies across the card and strengthens under the pointer (M26 D5). With `onOpen`, the whole
/// card opens its detail and a chevron brightens on hover; the title row is the accessible button for it.
struct StatTile<Footer: View>: View {
    let symbol: String
    let title: String
    let value: StatValue
    var detail: String?
    let accent: Color
    var onOpen: (() -> Void)?
    var openLabel: String?
    let footer: Footer
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    /// The icon tile's side: large enough for `IconTile`'s glow, so it reads as a small lit object.
    static var tileSize: CGFloat { 48 }

    init(symbol: String, title: String, value: StatValue, detail: String? = nil, accent: Color,
         onOpen: (() -> Void)? = nil, openLabel: String? = nil, @ViewBuilder footer: () -> Footer) {
        self.symbol = symbol
        self.title = title
        self.value = value
        self.detail = detail
        self.accent = accent
        self.onOpen = onOpen
        self.openLabel = openLabel
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            valueView
                .padding(.top, Metrics.section)
            if let detail {
                Text(detail)
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(2, reservesSpace: true)
                    .padding(.top, 3)
            }
            Spacer(minLength: Metrics.gap)
            Rectangle().fill(Palette.hairline).frame(height: 1).accessibilityHidden(true)
                .padding(.bottom, Metrics.inner)
            footer
        }
        .padding(Metrics.card)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accentWash(accent, lit: hovering && onOpen != nil, cornerRadius: Metrics.cardRadius)
        .glassSurface(cornerRadius: Metrics.cardRadius)
        .contentShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .onTapGesture { onOpen?() }
        .cardHover(accent, when: onOpen != nil)
        .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var header: some View {
        let row = HStack(spacing: Metrics.inner) {
            IconTile(symbol: symbol, accent: accent, size: Self.tileSize)
            Text(title).font(TypeScale.headline).lineLimit(1)
            Spacer(minLength: 4)
            if onOpen != nil {
                Image(systemName: "chevron.right")
                    .font(TypeScale.caption.weight(.bold))
                    .foregroundStyle(hovering ? Palette.cream : Palette.tertiary)
                    .offset(x: hovering && !reduceMotion ? 2 : 0)
                    .accessibilityHidden(true)
            }
        }
        if let onOpen {
            Button(action: onOpen) { row }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(openLabel ?? title)
                .accessibilityAddTraits(.isHeader)
        } else {
            row.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder private var valueView: some View {
        switch value {
        case .bytes(let bytes):
            StatBytes(bytes: bytes)
        case .count(let count, let unit):
            StatReadout.text("\(count.formatted()) \(unit)")
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(count)))
                .animation(reduceMotion ? nil : Motion.snappy, value: count)
        case .text(let text):
            StatReadout.text(text)
        }
    }
}

/// A stat's figure with its unit set lighter: "284.8" in `statValue`, "MB" smaller and in `Palette.secondary`.
/// The figure is the first word when it starts with a digit (`Format.bytes`, "34 items", "9 to check"); any
/// other text ("Needs access") stays as it is.
enum StatReadout {
    static func text(_ formatted: String) -> Text {
        guard formatted.first?.isNumber == true, let space = formatted.firstIndex(of: " "),
              formatted[formatted.index(after: space)...].first?.isLetter == true else {
            return Text(formatted).font(TypeScale.statValue).monospacedDigit()
        }
        let number = Text(formatted[..<space]).font(TypeScale.statValue)
        let unit = Text(formatted[space...]).font(TypeScale.title.weight(.medium)).foregroundStyle(Palette.secondary)
        return (number + unit).monospacedDigit()
    }
}

/// `CountingBytes` for a stat tile: counts up on appear (`Motion.reveal`) and rolls to new values, drawn through
/// `StatReadout` so the unit sits lighter. Static under Reduce Motion.
private struct StatBytes: View {
    let bytes: Int64
    @State private var shown: Double = 0
    @State private var settled = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Group {
            if settled || reduceMotion {
                StatReadout.text(Format.bytes(bytes)).rollingNumber(Double(bytes))
            } else {
                StatCountUp(value: shown)
            }
        }
        .onAppear { Motion.perform(reduceMotion, Motion.reveal) { shown = Double(bytes) } }
        .onChange(of: bytes) { _, new in
            guard !settled else { return }
            Motion.perform(reduceMotion, Motion.reveal) { shown = Double(new) }
        }
        .task {
            try? await Task.sleep(for: .seconds(1.2)) // CountingBytes' settle: the count-up is over, values roll from here
            shown = Double(bytes)
            settled = true
        }
        .accessibilityLabel(Format.bytes(bytes))
    }
}

private struct StatCountUp: View, Animatable {
    var value: Double
    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        StatReadout.text(Format.bytes(Int64(value.rounded())))
    }
}

extension View {
    /// A faint wash of the module accent across a card, from its lit top-left corner; `lit` strengthens it under
    /// the pointer. Goes under `glassSurface` so it sits between the glass and the content (M26 D5).
    func accentWash(_ accent: Color, lit: Bool, cornerRadius: CGFloat) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(lit ? 0.20 : 0.11), accent.opacity(lit ? 0.05 : 0.02)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .allowsHitTesting(false)
        }
    }
}
