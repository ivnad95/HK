import HousekeepingCore
import SwiftUI

/// A module: its squircle tile, name and last-result badge; a tinted capsule glides to the selected row.
struct SidebarRow: View {
    let module: ModuleID
    let collapsed: Bool
    let selected: Bool
    let badge: String?
    let selection: Namespace.ID
    let onHover: (Bool) -> Void
    let action: () -> Void
    @State private var hovering = false
    @FocusState private var isFocused: Bool
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let style = ModuleStyle.of(module)
        Button(action: action) {
            HStack(spacing: Metrics.compact) {
                IconTile(symbol: style.symbol, accent: style.accent, size: collapsed ? 28 : 24, prominent: selected)
                    .opacity(selected || hovering ? 1 : 0.88)
                    .overlay(alignment: .topTrailing) {
                        if collapsed && badge != nil {
                            // While collapsed, a dot says there's a result; the hover label shows it.
                            Circle().fill(style.accent)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().strokeBorder(Palette.backgroundTop, lineWidth: 1.5))
                                .offset(x: 3, y: -3)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .frame(width: 24)
                if !collapsed {
                    Text(style.title)
                        .font(TypeScale.body.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected || hovering ? Palette.cream : Palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .transition(reduceMotion ? .identity : .sidebarText)
                    Spacer(minLength: 2)
                    if let badge {
                        Badge(text: badge, tint: selected ? style.accent : Palette.cream)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)
                            .transition(reduceMotion ? .identity : .sidebarText)
                    }
                }
            }
            .padding(.horizontal, collapsed ? 0 : 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: collapsed ? .center : .leading)
            .background {
                if selected {
                    let accent = style.accent
                    let capsule = Capsule(style: .continuous)
                    // A dark capsule so cream text keeps its contrast; the accent lives in the rim and the bar.
                    capsule
                        .fill(LinearGradient(colors: [Palette.backgroundInk.opacity(0.52), Palette.backgroundInk.opacity(0.30)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(capsule.fill(accent.opacity(0.12)))
                        .overlay(capsule.strokeBorder(LinearGradient(colors: [.white.opacity(0.50), accent.opacity(0.42), .white.opacity(0.08)],
                                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1))
                        // No glow: it was re-blurred on every frame of the slide (M26 D6). The sidebar is glass, so the
                        // selection stays a quiet fill on macOS 26 too (glass never stacks on glass).
                        .matchedGeometryEffect(id: "sidebar.selection", in: selection)
                } // the hover wash comes from `pressable`
            }
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(style.accent).frame(width: 3, height: 16).allowsHitTesting(false) }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
            .pressable(lift: false, onHover: { inside in hovering = inside; onHover(inside) }) // M26 D3
            .pressableScale(false)
            .focusRing(style.accent, isFocused: isFocused)
            .magneticHover(hovering, offset: CGSize(width: hovering ? 2 : 0, height: 0))
            .contentShape(.focusEffect, Capsule(style: .continuous)) // the keyboard focus ring follows the row
            .focused($isFocused)
        }
        .buttonStyle(.plain)
        // No `.help`: the collapsed sidebar shows its own label at once, and the expanded one shows the name.
        .accessibilityLabel(style.title)
        .accessibilityValue(badge.map { "Last result \($0)" } ?? "")
        .accessibilityHint(style.claim)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(reduceMotion ? nil : Motion.snappy, value: badge)
    }
}

/// A section's caption while expanded; a short hairline in the same height while collapsed, so rows never move
/// up or down when the sidebar changes width.
struct SidebarSectionHeader: View {
    let title: String
    let showDivider: Bool
    let collapsed: Bool
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ZStack(alignment: collapsed ? .center : .bottomLeading) {
            if collapsed {
                if showDivider {
                    Capsule().fill(Palette.cream.opacity(0.12)).frame(width: 18, height: 1.5)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            } else {
                SectionCaption(title)
                    .padding(.leading, Metrics.control)
                    .padding(.bottom, 3)
                    .fixedSize()
                    .transition(reduceMotion ? .identity : .sidebarText)
            }
        }
        .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
        .frame(height: 24)
    }
}

/// History and Settings: an icon and a label, with a quiet highlight.
struct UtilityRow: View {
    let symbol: String
    let title: String
    let collapsed: Bool
    let selected: Bool
    let onHover: (Bool) -> Void
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        HStack(spacing: Metrics.control) {
            Image(systemName: symbol)
                .font(TypeScale.subtitle)
                .frame(width: 24)
                .accessibilityHidden(true)
            if !collapsed {
                Text(title).font(TypeScale.body)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .transition(reduceMotion ? .identity : .sidebarText)
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(selected || hovering ? Palette.cream : Palette.secondary)
        .padding(.horizontal, collapsed ? 0 : 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
        .background {
            if selected { Capsule(style: .continuous).fill(Palette.cream.opacity(0.10)) } // hover wash: `pressable`
        }
        .overlay(alignment: .leading) {
            if selected { Capsule().fill(Color.white.opacity(0.76)).frame(width: 2, height: 15).allowsHitTesting(false) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
        .pressable(lift: false, onHover: { inside in hovering = inside; onHover(inside) }) // M26 D3
        .contentShape(.focusEffect, Capsule(style: .continuous)) // the keyboard focus ring follows the row
    }
}

/// The chevron in a glass circle: expands the sidebar (and keeps it so, saved) or collapses it to icons.
struct SidebarToggle: View {
    let collapsed: Bool
    let onHover: (Bool) -> Void
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: Metrics.control) {
                Image(systemName: "chevron.right")
                    .font(TypeScale.caption.weight(.bold))
                    // Flips over (never points up or down) as the width changes.
                    .rotation3DEffect(.degrees(collapsed ? 0 : 180), axis: (x: 0, y: 1, z: 0))
                    .foregroundStyle(hovering ? Palette.cream : Palette.secondary)
                    .frame(width: 28, height: 28)
                    .glassCircle(interactive: true)
                    .frame(width: 24) // centred on the icon column above
                    .accessibilityHidden(true)
                if !collapsed {
                    Text("Collapse sidebar").font(TypeScale.label.weight(.regular))
                        .foregroundStyle(hovering ? Palette.secondary : Palette.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .transition(reduceMotion ? .identity : .sidebarText)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, collapsed ? 0 : 8)
            .padding(.vertical, Metrics.pair)
            .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
            .pressable(lift: false, onHover: { inside in hovering = inside; onHover(inside) }) // M26 D3
            .contentShape(.focusEffect, Capsule(style: .continuous)) // the keyboard focus ring follows the row
        }
        .buttonStyle(.plain)
        .keyboardShortcut("s", modifiers: [.command, .control]) // the usual Show/Hide Sidebar shortcut
        .accessibilityLabel(collapsed ? "Expand sidebar" : "Collapse sidebar")
        .accessibilityHint(collapsed ? "Shows the module names on every screen, also while reviewing"
                                     : "Shows icons only. Hover over an icon to see its name")
    }
}

/// The name beside a hovered icon: a small glass capsule, with the module's accent as a dot.
struct SidebarHoverLabel: View {
    static let height: CGFloat = 30
    let title: String
    var detail: String?
    var accent: Color?

    var body: some View {
        HStack(spacing: 7) {
            if let accent {
                Circle().fill(accent).frame(width: 7, height: 7).shadow(color: accent.opacity(0.6), radius: 4)
            }
            Text(title).font(TypeScale.rowTitle).foregroundStyle(Palette.cream)
            if let detail {
                Text(detail).font(TypeScale.note).monospacedDigit().foregroundStyle(Palette.tertiary)
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.horizontal, Metrics.inner)
        .frame(maxHeight: .infinity)
        // Dense glass: it floats over review text, which mustn't show through the name.
        .glassCapsule(tint: Palette.backgroundTop.opacity(0.92))
        .elevated(.rest)
    }
}

extension AnyTransition {
    /// Labels arrive once the sidebar has mostly widened, and leave before it narrows.
    static var sidebarText: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(x: -4)).animation(Motion.quick.delay(0.12)),
                    removal: .opacity.animation(Motion.quick))
    }

    /// A subtle fade and slide from the sidebar.
    static var hoverLabel: AnyTransition {
        .opacity.combined(with: .offset(x: -6)).combined(with: .scale(scale: 0.96, anchor: .leading))
    }
}
