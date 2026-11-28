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
    @State private var hoverLocation: CGPoint = .zero
    @State private var cardSize: CGSize = CGSize(width: 200, height: 100)
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let nx = cardSize.width > 0 ? max(-1.0, min(1.0, (hoverLocation.x / cardSize.width - 0.5) * 2)) : 0
        let ny = cardSize.height > 0 ? max(-1.0, min(1.0, (hoverLocation.y / cardSize.height - 0.5) * 2)) : 0
        let pitch = hovering && !reduceMotion ? -ny * 2.2 : 0
        let yaw = hovering && !reduceMotion ? nx * 2.5 : 0

        content
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { cardSize = geo.size }
                        .onChange(of: geo.size) { _, new in cardSize = new }
                }
            }
            .background {
                shape.fill(accent.opacity(hovering ? 0.26 : 0)).blur(radius: 26)
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            accent.opacity(hovering ? 0.70 : 0.05),
                            accent.opacity(0.04),
                            accent.opacity(hovering ? 0.40 : 0.04)
                        ],
                        startPoint: UnitPoint(x: 0.5 + nx * 0.4, y: 0.5 + ny * 0.4),
                        endPoint: UnitPoint(x: 0.5 - nx * 0.4, y: 0.5 - ny * 0.4)
                    ),
                    lineWidth: 1
                )
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(false)
            }
            .scaleEffect(hovering && !reduceMotion ? 1.012 : 1)
            .rotation3DEffect(.degrees(pitch), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(yaw), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .elevated(.floating, visible: hovering) // M26 D1: the top of the depth ramp
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    hoverLocation = loc
                    if !hovering {
                        Motion.perform(reduceMotion, Motion.snappy) { hovering = true }
                    }
                case .ended:
                    Motion.perform(reduceMotion, Motion.snappy) {
                        hovering = false
                        hoverLocation = CGPoint(x: cardSize.width / 2, y: cardSize.height / 2)
                    }
                }
            }
    }
}
