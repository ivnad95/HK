import SwiftUI

extension View {
    /// Hover on a glass card: a soft glow in the accent, a lit rim and a slight lift. Without Reduce Motion it
    /// eases in; with it, the glow simply appears (no scale).
    func cardHover(_ accent: Color, cornerRadius: CGFloat = Metrics.cardRadius) -> some View {
        modifier(CardHover(accent: accent, cornerRadius: cornerRadius))
    }

    /// The same, only when the card does something on click: a card with nothing to open stays quiet (M23).
    @ViewBuilder func cardHover(_ accent: Color, when interactive: Bool, cornerRadius: CGFloat = Metrics.cardRadius) -> some View {
        if interactive { cardHover(accent, cornerRadius: cornerRadius) } else { self }
    }
}

private struct CardHover: ViewModifier {
    let accent: Color
    let cornerRadius: CGFloat
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .overlay {
                // Drawn above the card, never intercepting clicks. One rim and one wash: no blur per frame.
                shape.strokeBorder(accent.opacity(hovering ? 0.42 : 0), lineWidth: 1)
                    .background(shape.fill(accent.opacity(hovering ? 0.05 : 0)))
                    .allowsHitTesting(false)
            }
            .scaleEffect(hovering && !reduceMotion ? 1.006 : 1)
            .onHover { inside in
                Motion.perform(reduceMotion, Motion.quick) { hovering = inside }
            }
    }
}
