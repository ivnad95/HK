import SwiftUI

/// Buttons and badges of the menu-bar window. Solid fills drawn by us (no glass), so they read the same on any desktop
/// and in either system appearance. Press: a quick scale spring; hover: a brighter fill. Static under Reduce Motion.

/// Free action fill: mint.
private let freeFill = LinearGradient(colors: [Palette.mint.opacity(0.95), Palette.mint.opacity(0.78)],
                                      startPoint: .top, endPoint: .bottom)

private func fill(for tint: Color) -> LinearGradient {
    if tint == Palette.mint { return freeFill }
    return LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.78)], startPoint: .top, endPoint: .bottom)
}

/// A compact capsule button inside a card. `prominent`: a solid accent fill with dark text (the card's one action).
struct CompanionPillButtonStyle: ButtonStyle {
    var tint: Color = Palette.cream
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let quietInk = tint == Palette.cream ? CompanionInk.primary : tint
        configuration.label
            .font(TypeScale.note.weight(.semibold))
            .foregroundStyle(prominent ? CompanionInk.onAccent : quietInk)
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background {
                if prominent {
                    Capsule().fill(fill(for: tint))
                } else {
                    Capsule().fill(tint.opacity(hovering && isEnabled ? 0.17 : 0.10))
                }
            }
            .overlay {
                Capsule().strokeBorder(prominent
                    ? LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0)], startPoint: .top, endPoint: .center)
                    : LinearGradient(colors: [tint.opacity(0.24), tint.opacity(0.08)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75)
            }
            .shadow(color: prominent ? tint.opacity(hovering ? 0.5 : 0.32) : .clear, radius: hovering ? 9 : 6, y: 2)
            .opacity(isEnabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(reduceMotion ? nil : Motion.snappy, value: configuration.isPressed)
            .contentShape(Capsule())
            .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
    }
}

/// The window's primary action (Run Smart Care): a full-width capsule with a soft glow.
struct CompanionPrimaryButtonStyle: ButtonStyle {
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let glowTint = Palette.mint
        configuration.label
            .font(TypeScale.bodyStrong)
            .foregroundStyle(CompanionInk.onAccent)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(Capsule().fill(LinearGradient(colors: [Palette.pool, Palette.mint], startPoint: .top, endPoint: .bottom)))
            .overlay {
                Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.62), .white.opacity(0.08)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .shadow(color: glowTint.opacity(hovering ? 0.50 : 0.32), radius: hovering ? 16 : 11, y: 5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .brightness(configuration.isPressed ? -0.05 : (hovering ? 0.03 : 0))
            .animation(reduceMotion ? nil : Motion.snappy, value: configuration.isPressed)
            .contentShape(Capsule())
            .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
    }
}

/// A small round button with an SF Symbol (header: Refresh, Settings). Always labelled for VoiceOver.
struct CompanionIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(TypeScale.label.weight(.semibold))
                .foregroundStyle(hovering ? CompanionInk.primary : CompanionInk.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Palette.cream.opacity(hovering ? 0.13 : 0.075)))
                .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.03)],
                                                              startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Plain content with a press scale (rows and icon buttons).
struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.93
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .animation(reduceMotion ? nil : Motion.snappy, value: configuration.isPressed)
    }
}

/// A small tinted capsule with an optional dot (pressure level, Low, counts).
struct CompanionBadge: View {
    let text: String
    let tint: Color
    var dot = true

    var body: some View {
        HStack(spacing: 5) {
            if dot {
                Circle().fill(tint).frame(width: 6, height: 6).shadow(color: tint.opacity(0.8), radius: 2.5)
            }
            Text(text).font(TypeScale.caption.weight(.semibold)).monospacedDigit().lineLimit(1)
                .contentTransition(.interpolate)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, Metrics.compact)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.24), lineWidth: 0.5))
    }
}

/// A small round × button (always labelled).
struct CloseButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(TypeScale.badge)
                .foregroundStyle(CompanionInk.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Palette.cream.opacity(0.09)))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}
