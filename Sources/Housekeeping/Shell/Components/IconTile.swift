import SwiftUI

/// A continuous-corner squircle with a top-lit gradient in the accent and an inner rim; the symbol sits in it.
/// Replaces the old circle badges.
struct IconTile: View {
    /// A quiet, colourless tile (files, folders, unknown apps).
    static let neutral = Palette.cream.opacity(0.55)

    let symbol: String
    var accent: Color = Palette.cream
    var size: CGFloat = 32
    /// Stronger fill, for the one tile that leads a screen (landing hero, status).
    var prominent = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
        Self.glyph(symbol, accent: accent, size: size)
            .background {
                ZStack {
                    shape.fill(LinearGradient(colors: [accent.opacity(prominent ? 0.62 : 0.40), accent.opacity(prominent ? 0.22 : 0.12)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    // Light from above: a soft sheen on the upper half.
                    shape.fill(LinearGradient(colors: [.white.opacity(prominent ? 0.27 : 0.14), .clear],
                                              startPoint: .topLeading, endPoint: .center))
                    if prominent {
                        shape.inset(by: 3).strokeBorder(.white.opacity(0.10), lineWidth: 1)
                    }
                }
            }
            .overlay { Self.rim(shape, accent: accent, size: size) }
            .shadow(color: accent.opacity(size >= 48 ? 0.32 : 0), radius: size * 0.28, y: size * 0.06)
            .accessibilityHidden(true)
    }

    /// The inner rim: bright at the top, fading out at the bottom. Shared with `BrandMark`'s disc.
    static func rim<S: InsettableShape>(_ shape: S, accent: Color, size: CGFloat) -> some View {
        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.34), accent.opacity(0.18), .white.opacity(0.04)],
                                          startPoint: .top, endPoint: .bottom), lineWidth: max(0.75, size / 48))
    }

    /// The tile's glyph alone, exactly as the tile draws it (font, rendering mode, gradient): the one source for
    /// both the tile and the hero's Core Animation pulse (`ActivityMotion`), so the two can't drift (M26 D10).
    static func glyph(_ symbol: String, accent: Color, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(LinearGradient(colors: [Palette.cream, accent.opacity(0.9)],
                                            startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
