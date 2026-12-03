import SwiftUI

/// A module or action icon as a small lit object: a tinted squircle with a dense crown, a specular blob on the lit
/// corner, a caustic glow along the bottom inside edge and a solid rim — the language the Storage Atlas islands and
/// the reference artwork share. The glyph stays an SF Symbol, so it is crisp at every scale and needs no assets.
///
/// Everything is a gradient or a stroke on a static layer: no blur, no timer, nothing that redraws per frame.
struct GlossyIcon: View {
    let symbol: String
    var accent: Color = Palette.cream
    var size: CGFloat = 32
    /// The tile that leads a screen: taller crown, brighter gloss, deeper shadow.
    var prominent = false
    @Environment(\.accessibilityReduceTransparency) private var opaque

    /// The removable shine animates only on hover of a parent; that lives in `cardHover`, not here.
    var body: some View {
        let radius = size * (prominent ? 0.34 : 0.30)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Self.glyph(symbol, size: size, prominent: prominent)
            .background {
                ZStack {
                    if opaque {
                        shape.fill(accent.opacity(0.92))
                    } else {
                        // Body: dense at the crown, thinner through the middle, a bounce of colour at the foot.
                        shape.fill(LinearGradient(stops: [
                            .init(color: accent.opacity(prominent ? 0.98 : 0.92), location: 0),
                            .init(color: accent.opacity(0.52), location: 0.48),
                            .init(color: accent.opacity(0.80), location: 0.86),
                            .init(color: accent.opacity(0.96), location: 1),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing))
                        // Specular: the room's key light, upper left.
                        shape.fill(RadialGradient(colors: [.white.opacity(prominent ? 0.62 : 0.48),
                                                           .white.opacity(0.10), .clear],
                                                  center: UnitPoint(x: 0.28, y: 0.20),
                                                  startRadius: 0, endRadius: size * 0.82))
                        // Caustic: light gathered along the bottom inside edge.
                        shape.fill(RadialGradient(colors: [.white.opacity(0.30), .clear],
                                                  center: UnitPoint(x: 0.62, y: 0.96),
                                                  startRadius: 0, endRadius: size * 0.62))
                        // A soft cap across the top half.
                        shape.fill(LinearGradient(colors: [.white.opacity(0.22), .clear],
                                                  startPoint: .top, endPoint: .center))
                    }
                }
                .clipShape(shape)
            }
            .overlay {
                // Solid rim: bright where the light enters, dark where it leaves.
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.72), accent.opacity(0.55), .black.opacity(0.28)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: max(0.75, size / 46))
            }
            .overlay {
                // The visible cross-section, one step inside the rim.
                shape.inset(by: max(1.2, size * 0.07))
                    .strokeBorder(.white.opacity(opaque ? 0 : 0.18), lineWidth: 0.6)
            }
            .shadow(color: .black.opacity(opaque ? 0 : (prominent ? 0.38 : 0.24)),
                    radius: size * 0.17, y: size * 0.10)
            .accessibilityHidden(true)
    }

    private static func glyph(_ symbol: String, size: CGFloat, prominent: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(LinearGradient(colors: [.white, .white.opacity(0.84)], startPoint: .top, endPoint: .bottom))
            .shadow(color: .black.opacity(0.30), radius: max(0.5, size * 0.03), y: max(0.5, size * 0.02))
            .frame(width: size, height: size)
    }
}
