import CoreGraphics
import SwiftUI

/// One 96×96 tile of white noise, generated once and reused everywhere as `ImagePaint`. Two jobs: it gives glass a
/// material texture instead of a synthetic flat fill, and at very low opacity it dithers the large window gradients
/// so they don't band on 8-bit panels. Deterministic seed, so screenshots don't shimmer between runs.
enum GlassNoise {
    static let image: Image = {
        let side = 96
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for index in 0..<(side * side) {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            // White at 32–55 % alpha; premultiplied, so every channel carries the alpha.
            let alpha = UInt8(82 + (state >> 33) % 58)
            pixels[index * 4] = alpha
            pixels[index * 4 + 1] = alpha
            pixels[index * 4 + 2] = alpha
            pixels[index * 4 + 3] = alpha
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cg = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return Image(systemName: "circle") }
        return Image(decorative: cg, scale: 2)
    }()

    /// A tiled fill in the given shape.
    static func fill<S: Shape>(_ shape: S, opacity: Double) -> some View {
        shape.fill(ImagePaint(image: image, scale: 2)).opacity(opacity).allowsHitTesting(false)
    }
}

/// Gloss: what makes a panel read as a slab of glass with thickness rather than a frosted sticker. Applied as an
/// overlay by `GlassSurface`, so the content underneath is untouched.
///
/// Order, all clipped to the shape: inner shade on the shadow side → diagonal sheen across the lit half → fine
/// grain → solid bevel (bright arc upper-left, dark exit line lower-right) → an inset hairline at the edge, the
/// visible cross-section. Nothing here animates or blurs per frame, so it costs one composite per surface.
struct GlassGloss<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color? = nil
    /// 0.85 quiet, 1 regular, 1.15 prominent (hero, sheets).
    var intensity: Double = 1
    /// A soft bloom under a floating surface.
    var glow = false
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let isOpaque = opaque || GlassSupport.forceOpaque
        let isHighContrast = contrast == .increased || GlassSupport.forceHighContrast
        if isOpaque {
            content.overlay {
                shape.strokeBorder(isHighContrast ? Palette.cream.opacity(0.65) : Palette.stroke,
                                   lineWidth: isHighContrast ? 1.5 : 1).allowsHitTesting(false)
            }
        } else {
            content
                .overlay {
                    ZStack {
                        shape.fill(LinearGradient(colors: [.clear, .black.opacity(0.14 * intensity)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                        shape.fill(LinearGradient(stops: [
                            .init(color: (tint ?? Palette.pool).opacity(0.09 * intensity), location: 0),
                            .init(color: .clear, location: 0.55),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing))
                        GlassNoise.fill(shape, opacity: 0.020)
                        if isHighContrast {
                            shape.strokeBorder(Palette.cream.opacity(0.65), lineWidth: 1.5)
                        } else {
                            bevel
                        }
                    }
                    .opticalFresnelOverlay(tint: tint ?? Palette.pool, intensity: intensity, active: intensity >= 0.95)
                    .clipShape(shape)
                    .allowsHitTesting(false)
                }
                .shadow(color: Color.black.opacity(glow ? 0.22 : 0),
                        radius: glow ? 18 : 0, y: glow ? 8 : 0)
        }
    }

    /// The lit arc and the exit line. `AngularGradient` angles run clockwise from +x with y down, so 225° is
    /// upper-left: that is where the key light lands on every surface in the app.
    private var bevel: some View {
        shape.strokeBorder(
            AngularGradient(stops: [
                .init(color: .white.opacity(0.05), location: 0.00),
                .init(color: .white.opacity(0.28 * intensity), location: 0.07),
                .init(color: (tint ?? Palette.pool).opacity(0.24 * intensity), location: 0.20),
                .init(color: .white.opacity(0.05), location: 0.38),
                .init(color: .black.opacity(0.22), location: 0.55),
                .init(color: .white.opacity(0.04), location: 0.74),
                .init(color: .white.opacity(0.05), location: 1.00),
            ], center: .center, startAngle: .degrees(198), endAngle: .degrees(558)),
            lineWidth: 1.1
        )
    }
}

extension View {
    /// See `GlassGloss`. Used by `GlassSurface`; call it directly only for a shape that isn't a glass container
    /// (the Scan lens, a hero tile).
    func glassGloss<S: InsettableShape>(_ shape: S, tint: Color? = nil, intensity: Double = 1,
                                        glow: Bool = false) -> some View {
        modifier(GlassGloss(shape: shape, tint: tint, intensity: intensity, glow: glow))
    }
}
