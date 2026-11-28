import SwiftUI

/// A layered module illustration with a short entrance and a glass reflection.
struct HeroTileFan: View {
    let symbol: String
    /// Up to two symbols for the tiles behind.
    let behind: [String]
    let accent: Color
    var size: CGFloat = 92
    @State private var fanned = false
    @State private var reflected = false
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.animateEntrance) private var animateEntrance

    var body: some View {
        let open = fanned || reduceMotion || !animateEntrance
        ZStack {
            ForEach(Array(behind.prefix(2).enumerated()), id: \.offset) { index, symbol in
                let side: CGFloat = index == 0 ? -1 : 1
                IconTile(symbol: symbol, accent: accent, size: size * 0.63)
                    .opacity(0.78)
                    .rotationEffect(.degrees(open ? side * (hovering && !reduceMotion ? 17 : 11) : 0))
                    .offset(x: open ? side * size * (hovering && !reduceMotion ? 0.73 : 0.65) : 0, y: open ? size * 0.11 : 4)
                    .scaleEffect(open ? 1 : 0.8)
            }
            IconTile(symbol: symbol, accent: accent, size: size, prominent: true)
                .overlay {
                    if !reduceMotion && animateEntrance {
                        LinearGradient(colors: [.clear, .white.opacity(0.28), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: size * 0.5, height: size * 1.5)
                            .rotationEffect(.degrees(24))
                            .offset(x: reflected ? size : -size)
                            .frame(width: size, height: size)
                            .clipShape(RoundedRectangle(cornerRadius: size * 0.29))
                    }
                }
                .scaleEffect(open ? 1 : 0.9)
                .offset(y: hovering && !reduceMotion ? -4 : 0)
        }
        .frame(width: size * 2.6, height: size * 1.22)
        .onAppear {
            Motion.perform(reduceMotion || !animateEntrance, Motion.spring.delay(0.06)) { fanned = true }
            Motion.perform(reduceMotion || !animateEntrance, Motion.reflection.delay(0.12)) { reflected = true }
        }
        .onHover { inside in
            Motion.perform(reduceMotion, Motion.snappy) { hovering = inside }
        }
        .accessibilityHidden(true)
    }
}
