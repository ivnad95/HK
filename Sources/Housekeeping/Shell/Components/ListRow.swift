import SwiftUI

/// What leads a `ListRow`: a symbol in an `IconTile`, or an app's own icon.
enum RowIcon {
    case tile(String, Color)
    case app(bundleID: String?, fallback: String)
}

/// The list row of design v2: 44 pt minimum, leading accessories (checkbox, disclosure) and icon, title over a
/// secondary line, a trailing value. Soft hover fill; the selected row sits in a tinted capsule that glides
/// between rows when given a namespace. Callers add their own accessibility and `.contextMenu`.
struct ListRow<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    /// The subtitle is a working label ("Measuring…"): it sweeps (M25).
    var working = false
    var value: String?
    var icon: RowIcon?
    var iconSize: CGFloat = 28
    var selected = false
    var accent: Color = Palette.amber
    var minHeight: CGFloat = Metrics.rowHeight
    var titleTruncation: Text.TruncationMode = .tail
    /// Small glyph after the title (e.g. "review before removing").
    var titleSymbol: (name: String, color: Color, label: String)?
    /// The selection capsule glides between rows sharing this namespace.
    var selection: Namespace.ID?
    let leading: Leading
    let trailing: Trailing

    init(title: String, subtitle: String? = nil, value: String? = nil, icon: RowIcon? = nil, iconSize: CGFloat = 28,
         selected: Bool = false, accent: Color = Palette.amber, minHeight: CGFloat = Metrics.rowHeight,
         titleTruncation: Text.TruncationMode = .tail, titleSymbol: (name: String, color: Color, label: String)? = nil,
         selection: Namespace.ID? = nil, working: Bool = false,
         @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.working = working
        self.value = value
        self.icon = icon
        self.iconSize = iconSize
        self.selected = selected
        self.accent = accent
        self.minHeight = minHeight
        self.titleTruncation = titleTruncation
        self.titleSymbol = titleSymbol
        self.selection = selection
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Metrics.compact) {
            leading
            if let icon { iconView(icon) }
            VStack(alignment: .leading, spacing: Metrics.pair) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(TypeScale.body.weight(selected ? .semibold : .regular))
                        .foregroundStyle(Palette.cream)
                        .lineLimit(1)
                        .truncationMode(titleTruncation)
                        .help(title) // the full name when it's truncated (M22 TS-2)
                    if let titleSymbol {
                        Image(systemName: titleSymbol.name)
                            .font(TypeScale.fine)
                            .foregroundStyle(titleSymbol.color)
                            .help(titleSymbol.label)
                            .accessibilityLabel(titleSymbol.label)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(TypeScale.caption)
                        // Cream inside the selected capsule: secondary fell to 3.7:1 on amber over a lit card (M26 D2).
                        .foregroundStyle(selected ? Palette.cream : Palette.tertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(subtitle)
                        .workingText(working)
                }
            }
            Spacer(minLength: 6)
            trailing
            if let value {
                Text(value)
                    .font(TypeScale.rowDetail)
                    .monospacedDigit()
                    .foregroundStyle(selected ? Palette.cream : Palette.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 64, alignment: .trailing) // a steady column, so dates beside it don't wobble
            }
        }
        .padding(.horizontal, Metrics.control)
        .padding(.vertical, 5)
        .frame(minHeight: minHeight)
        .background { highlight }
        .pressable(in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous), lift: false) // M26 D3
    }

    @ViewBuilder private var highlight: some View {
        if selected { // the hover wash comes from `pressable`
            let capsule = Capsule(style: .continuous)
            let fill = capsule
                .fill(LinearGradient(colors: [accent.opacity(0.22), accent.opacity(0.10)], startPoint: .top, endPoint: .bottom))
                .overlay(capsule.strokeBorder(LinearGradient(colors: [accent.opacity(0.45), accent.opacity(0.08)],
                                                             startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
            if let selection {
                fill.matchedGeometryEffect(id: "list.selection", in: selection)
            } else {
                fill
            }
        }
    }

    @ViewBuilder private func iconView(_ icon: RowIcon) -> some View {
        switch icon {
        case .tile(let symbol, let color):
            IconTile(symbol: symbol, accent: color, size: iconSize)
        case .app(let bundleID, let fallback):
            AsyncAppIcon(source: .bundleID(bundleID ?? ""), size: iconSize, fallback: fallback, fallbackTint: Palette.cream)
        }
    }
}

extension ListRow where Leading == EmptyView, Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, value: String? = nil, icon: RowIcon? = nil, iconSize: CGFloat = 28,
         selected: Bool = false, accent: Color = Palette.amber, minHeight: CGFloat = Metrics.rowHeight,
         working: Bool = false) {
        self.init(title: title, subtitle: subtitle, value: value, icon: icon, iconSize: iconSize, selected: selected,
                  accent: accent, minHeight: minHeight, working: working, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}
