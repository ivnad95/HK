import SwiftUI

/// The light a glass sphere catches and bends, shared by every way a sphere is drawn:
/// - a soft specular hot spot high on the lit side with a small sharp glint, over a broad sheen
///   (it leans slightly towards the pointer on the hovered sphere);
/// - the floor's light pool reflected low on the far side, and light that passed through the glass
///   gathered along the lower inside edge (caustic);
/// - a thin ambient-occlusion darkening inside the shadow-side rim;
/// - a gentle chromatic fringe just inside the rim: cool towards the light, warm away from it.
enum SphereLight {
    /// Towards the light, from the sphere's centre (screen coordinates, y down): up and to the left.
    static let key = CGVector(dx: -0.6, dy: -0.8)
    static let cool = Color(hex: 0x9CB6FF)
    static let warm = Color(hex: 0xFFB0A0)

    /// `tilt` (−1…1 each way) is where the pointer is over the sphere: the highlight leans that way.
    static func highlight(_ look: SphereLook, at center: CGPoint, tilt: CGVector = .zero, in context: inout GraphicsContext) {
        let r = look.radius
        guard r >= 5 else { return }
        // Locked spheres dim through their body (`SpherePainter`); their glass still catches the light.
        let k = (look.isProtected ? 0.88 : 1) * (look.isHovered ? 1.1 : 1)
        let light = lean(tilt)
        let toward = { (distance: CGFloat) in CGPoint(x: center.x + light.dx * distance, y: center.y + light.dy * distance) }
        let drift = CGPoint(x: tilt.dx * r * 0.05, y: tilt.dy * r * 0.05)

        switch look.body {
        case .glass:
            // A broad soft sheen over the lit half: the room's light on a curved surface.
            let sheen = toward(r * 0.38)
            context.fill(Path(ellipseIn: SpherePainter.square(sheen, r * 0.72)),
                         with: .radialGradient(Gradient(colors: [.white.opacity(0.17 * k), .white.opacity(0)]),
                                               center: sheen, startRadius: 0, endRadius: r * 0.72))
            guard r >= 7 else { return }
            // The key light's reflection: one soft hot spot high on the lit side, bright at its core and
            // fading fast, which is what makes a disc read as a ball.
            let spot = CGPoint(x: toward(r * 0.56).x + drift.x, y: toward(r * 0.56).y + drift.y)
            let reach = r * 0.36
            context.fill(Path(ellipseIn: SpherePainter.square(spot, reach)),
                         with: .radialGradient(Gradient(stops: [.init(color: .white.opacity(min(1, 0.95 * k)), location: 0),
                                                                .init(color: .white.opacity(0.5 * k), location: 0.28),
                                                                .init(color: .white.opacity(0.12 * k), location: 0.62),
                                                                .init(color: .white.opacity(0), location: 1)]),
                                               center: spot, startRadius: 0, endRadius: reach))
            guard r >= 14 else { return }
            // A small sharp glint on the hot spot, along the curve.
            glint(&context, at: CGPoint(x: toward(r * 0.66).x + drift.x, y: toward(r * 0.66).y + drift.y),
                  light: light, width: r * 0.12, height: r * 0.055, opacity: min(1, 0.75 * k))
        case .frosted:
            // Matte: one broad, soft sheen and no sharp highlight.
            let sheen = toward(r * 0.42)
            context.fill(Path(ellipseIn: SpherePainter.square(sheen, r * 0.7)),
                         with: .radialGradient(Gradient(colors: [.white.opacity(0.30), .white.opacity(0)]),
                                               center: sheen, startRadius: 0, endRadius: r * 0.7))
        case .group:
            let sheen = toward(r * 0.4)
            context.fill(Path(ellipseIn: SpherePainter.square(sheen, r * 0.6)),
                         with: .radialGradient(Gradient(colors: [.white.opacity(0.14), .white.opacity(0)]),
                                               center: sheen, startRadius: 0, endRadius: r * 0.6))
        }
    }

    /// Ambient occlusion: a thin darkening just inside the rim on the shadow side (lower right), fading
    /// out around the sides, so the sphere sits in its contact shadow. One radial fill whose centre is
    /// pushed towards the light: it reaches the rim only on the far side.
    static func occlusion(_ look: SphereLook, disc: Path, center: CGPoint, in context: inout GraphicsContext) {
        let r = look.radius
        guard r >= 8 else { return }
        let offset = r * 0.2
        let lit = CGPoint(x: center.x + key.dx * offset, y: center.y + key.dy * offset)
        // From `lit`, the shadow-side rim is 1.2 r away and the lit-side rim 0.8 r (location 0.67: clear).
        context.fill(disc, with: .radialGradient(Gradient(stops: [.init(color: .clear, location: 0.88),
                                                                  .init(color: .black.opacity(0.12), location: 0.95),
                                                                  .init(color: .black.opacity(0.22), location: 1)]),
                                                 center: lit, startRadius: 0, endRadius: r + offset))
    }

    /// Light that passed through the glass gathers along the bottom inside edge, away from the light:
    /// the floor's light pool reflected in the lower-right of the glass (a dim, wide sheen), a broad
    /// glow and a crisper band hugging the edge, in a lighter shade of the sphere's hue.
    static func caustic(_ look: SphereLook, disc: Path, center: CGPoint, unit: (CGFloat, CGFloat) -> CGPoint,
                        in context: inout GraphicsContext) {
        let r = look.radius
        let k = (look.isProtected ? 0.78 : 1) * (look.isHovered ? 1.12 : 1)
        var light = context
        light.blendMode = .plusLighter
        light.clip(to: disc)
        let pool = CGPoint(x: center.x - key.dx * r * 0.45, y: center.y - key.dy * r * 0.45)
        light.fill(disc, with: .radialGradient(Gradient(colors: [look.glow.opacity(0.11 * k), look.glow.opacity(0.04 * k), .clear]),
                                               center: pool, startRadius: 0, endRadius: r * 0.55))
        let focus = unit(0.6, 0.99)
        light.fill(disc, with: .radialGradient(Gradient(colors: [look.glow.opacity(0.3 * k), look.hue.opacity(0.1 * k), .clear]),
                                               center: focus, startRadius: 0, endRadius: r * 0.9))
        guard r >= 8 else { return }
        var band = light
        band.clip(to: Path(ellipseIn: SpherePainter.square(CGPoint(x: center.x - r * 0.03, y: center.y - r * 0.1), r * 0.99)),
                  options: .inverse)
        band.fill(disc, with: .radialGradient(Gradient(colors: [look.glow.opacity(min(1, 0.45 * k)), look.glow.opacity(0)]),
                                              center: focus, startRadius: 0, endRadius: r * 0.8))
    }

    /// Dispersion at the edge: a thin ring just inside the rim, cool on the lit side and warm on the
    /// far side, clear in between.
    static func chromaticEdge(_ look: SphereLook, center: CGPoint, in context: inout GraphicsContext) {
        let r = look.radius
        let width = max(0.75, min(2.2, r * 0.028))
        let k = look.isProtected ? 0.75 : 1
        // Angles run clockwise from +x (screen y points down): 45° is lower right, 225° upper left.
        let fringe = Gradient(stops: [.init(color: warm.opacity(0.3 * k), location: 0),
                                      .init(color: warm.opacity(0.55 * k), location: 0.125),
                                      .init(color: .clear, location: 0.3),
                                      .init(color: .clear, location: 0.42),
                                      .init(color: cool.opacity(0.35 * k), location: 0.53),
                                      .init(color: cool.opacity(0.65 * k), location: 0.625),
                                      .init(color: .clear, location: 0.8),
                                      .init(color: .clear, location: 0.9),
                                      .init(color: warm.opacity(0.3 * k), location: 1)])
        var light = context
        light.blendMode = .plusLighter
        light.stroke(Path(ellipseIn: SpherePainter.square(center, r - width * 1.7)),
                     with: .conicGradient(fringe, center: center), lineWidth: width)
    }

    /// The key light, leaning towards the pointer a little.
    static func lean(_ tilt: CGVector) -> CGVector {
        let x = key.dx + tilt.dx * 0.4, y = key.dy + tilt.dy * 0.4
        let length = max(0.0001, (x * x + y * y).squareRoot())
        return CGVector(dx: x / length, dy: y / length)
    }

    private static func glint(_ context: inout GraphicsContext, at point: CGPoint, light: CGVector,
                              width: CGFloat, height: CGFloat, opacity: Double) {
        var g = context
        g.translateBy(x: point.x, y: point.y)
        g.rotate(by: .radians(atan2(light.dy, light.dx) + .pi / 2)) // along the curve
        g.fill(Path(roundedRect: CGRect(x: -width / 2, y: -height / 2, width: width, height: height), cornerRadius: height / 2),
               with: .color(.white.opacity(opacity)))
    }
}
