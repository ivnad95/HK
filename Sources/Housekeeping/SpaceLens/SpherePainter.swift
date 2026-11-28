import HousekeepingCore
import SwiftUI

/// Paints a sphere's light model into a `GraphicsContext`, so the still map (one view per sphere), the
/// moving map (one canvas for the whole cloud) and macOS 14–25 look the same. Folders are clear glass:
/// a tinted, translucent ball lit from the upper left, denser towards the limb, with a rim light on the
/// shadow side, a gentle chromatic fringe, light gathered along the lower inside edge and a soft specular
/// hot spot (`SphereLight`).
/// Files are frosted and matte; groups are small neutral balls.
///
/// Order: contact shadow (underlay) → body → refracted backdrop → lower-hemisphere shade → ambient
/// occlusion inside the shadow-side rim → floor sheen and caustic → depth dimming → chromatic fringe →
/// rim → highlight → selection or hover ring.
enum SpherePainter {
    /// Below the sphere: the amber glow of a selected sphere, the contact shadow, and (glass) the
    /// light the sphere focuses into its own shadow.
    static func underlay(_ look: SphereLook, at center: CGPoint, in context: inout GraphicsContext) {
        let r = look.radius
        guard r >= 2 else { return }
        if look.isSelected {
            let reach = r + min(18, max(6, r * 0.28))
            context.fill(Path(ellipseIn: square(center, reach)),
                         with: .radialGradient(Gradient(stops: [.init(color: Palette.amber.opacity(0.5), location: r / reach),
                                                                .init(color: Palette.amber.opacity(0), location: 1)]),
                                               center: center, startRadius: 0, endRadius: reach))
        }
        // The view lifts while hovered; the shadow stays on the imagined floor, softer and wider.
        let lift: CGFloat = look.isHovered ? min(6, r * 0.12) : 0
        let floor = CGPoint(x: center.x + r * 0.05, y: center.y + r * 0.97 + lift)
        let spread: CGFloat = look.isHovered ? 1.12 : 1
        ellipse(&context, floor, rx: r * 0.98 * spread, ry: r * 0.26 * spread,
                colors: [.black.opacity(look.isHovered ? 0.16 : 0.22), .black.opacity(0)])
        ellipse(&context, floor, rx: r * 0.6 * spread, ry: r * 0.12 * spread,
                colors: [.black.opacity(look.isHovered ? 0.26 : 0.40), .black.opacity(0)])
        if look.body == .glass, r >= 14 {
            var light = context
            light.blendMode = .plusLighter
            ellipse(&light, CGPoint(x: floor.x + r * 0.06, y: floor.y + r * 0.01), rx: r * 0.3, ry: r * 0.065,
                    colors: [look.glow.opacity(look.isProtected ? 0.22 : 0.34), look.glow.opacity(0)])
        }
    }

    /// The sphere itself. With `overGlass`, real Liquid Glass sits underneath, so the body is only the
    /// denser edge. With `highlight: false`, the caller draws `SphereLight.highlight` itself (the still
    /// view does, so the highlight can follow the pointer).
    static func sphere(_ look: SphereLook, at center: CGPoint, overGlass: Bool, highlight: Bool = true,
                       in context: inout GraphicsContext) {
        let r = look.radius
        guard r >= 0.5 else { return }
        let disc = Path(ellipseIn: square(center, r))
        let unit = { (x: CGFloat, y: CGFloat) in CGPoint(x: center.x - r + 2 * r * x, y: center.y - r + 2 * r * y) }
        let glass = look.body == .glass
        body(look, disc: disc, center: center, unit: unit, overGlass: overGlass, in: &context)
        guard r >= 5 else { return }

        // Volume: the body darkens away from the key light (upper left) towards the shadow side, so the
        // disc reads as a lit ball, not a lens.
        let away = CGPoint(x: center.x - SphereLight.key.dx * r, y: center.y - SphereLight.key.dy * r)
        let lit = CGPoint(x: center.x + SphereLight.key.dx * r * 0.2, y: center.y + SphereLight.key.dy * r * 0.2)
        context.fill(disc, with: .linearGradient(Gradient(stops: [.init(color: .clear, location: 0),
                                                                  .init(color: .black.opacity(glass ? 0.12 : 0.14), location: 0.55),
                                                                  .init(color: .black.opacity(glass ? 0.34 : 0.36), location: 1)]),
                                                 startPoint: lit, endPoint: away))
        if glass {
            SphereLight.occlusion(look, disc: disc, center: center, in: &context)
            SphereLight.caustic(look, disc: disc, center: center, unit: unit, in: &context)
        }
        // Depth: further spheres are dimmer; protected ones a little dimmer still.
        let dim = look.depth * 0.34 + (look.isProtected ? 0.10 : 0)
        if dim > 0.005 { context.fill(disc, with: .color(.black.opacity(dim))) }
        if glass, r >= 10 { SphereLight.chromaticEdge(look, center: center, in: &context) }
        rim(look, center: center, unit: unit, in: &context)
        if highlight { SphereLight.highlight(look, at: center, in: &context) }

        if look.isSelected {
            let ring = max(1.5, min(3, r * 0.055))
            context.fill(disc, with: .radialGradient(Gradient(colors: [Palette.amber.opacity(0.02), Palette.amber.opacity(0.20)]),
                                                     center: center, startRadius: r * 0.4, endRadius: r))
            context.stroke(Path(ellipseIn: square(center, r - ring / 2)), with: .color(Palette.amber), lineWidth: ring)
        } else if look.isHovered {
            context.stroke(Path(ellipseIn: square(center, r - 0.75)), with: .color(Palette.cream.opacity(0.5)),
                           lineWidth: max(1, min(1.5, r * 0.03)))
        }
    }

    private static func body(_ look: SphereLook, disc: Path, center: CGPoint, unit: (CGFloat, CGFloat) -> CGPoint,
                             overGlass: Bool, in context: inout GraphicsContext) {
        let r = look.radius
        let deep = Palette.backgroundTop
        switch look.body {
        case .glass where overGlass:
            // Real glass carries the tint; paint how the shell's colour gathers towards the edge
            // (Fresnel), easing off right at the rim, where the glass bends the backdrop.
            let p = look.isProtected
            context.fill(disc, with: .radialGradient(Gradient(stops: [.init(color: look.hue.opacity(p ? 0.05 : 0.08), location: 0),
                                                                      .init(color: look.hue.opacity(p ? 0.10 : 0.14), location: 0.78),
                                                                      .init(color: look.hue.opacity(p ? 0.24 : 0.34), location: 0.92),
                                                                      .init(color: deep.opacity(0.24), location: 1)]),
                                                     center: center, startRadius: 0, endRadius: r))
        case .glass:
            // Painted glass: the backdrop shows through a tinted, translucent body whose colour deepens
            // towards the limb (Fresnel), the very edge going dark where the glass turns away from the eye.
            let p = look.isProtected
            context.fill(disc, with: .color(Palette.backgroundBottom.opacity(p ? 0.5 : 0.42)))
            context.fill(disc, with: .radialGradient(Gradient(stops: [.init(color: look.glow.opacity(p ? 0.14 : 0.2), location: 0),
                                                                      .init(color: look.hue.opacity(p ? 0.14 : 0.2), location: 0.5),
                                                                      .init(color: look.hue.opacity(p ? 0.24 : 0.34), location: 0.8),
                                                                      .init(color: look.hue.opacity(p ? 0.36 : 0.5), location: 0.93),
                                                                      .init(color: deep.opacity(0.6), location: 1)]),
                                                     center: unit(0.44, 0.42), startRadius: 0, endRadius: r * 1.02))
        case .frosted:
            // Milky and matte: an opaque, kind-tinted body with a broad, soft sheen.
            context.fill(disc, with: .color(Palette.backgroundBottom.opacity(0.85)))
            context.fill(disc, with: .radialGradient(Gradient(colors: [look.hue.opacity(0.92), look.hue.opacity(0.6), look.hue.opacity(0.3)]),
                                                     center: unit(0.36, 0.3), startRadius: 0, endRadius: r * 1.5))
        case .group:
            context.fill(disc, with: .radialGradient(Gradient(colors: [Palette.cream.opacity(0.18), Palette.cream.opacity(0.06)]),
                                                     center: unit(0.38, 0.32), startRadius: 0, endRadius: r * 1.4))
        }
    }

    /// A thin bright rim on glass (brightest towards the light, picking up the hue at the far side);
    /// a soft one on frosted spheres.
    private static func rim(_ look: SphereLook, center: CGPoint, unit: (CGFloat, CGFloat) -> CGPoint,
                            in context: inout GraphicsContext) {
        let r = look.radius
        let glass = look.body == .glass
        let width = glass ? max(0.6, min(1.4, r * 0.022)) : max(0.75, min(1.6, r * 0.03))
        let k = look.isProtected ? 0.7 : 1
        let stops: [Gradient.Stop] = glass
            ? [.init(color: .white.opacity(0.55 * k), location: 0), .init(color: .white.opacity(0.14 * k), location: 0.36),
               .init(color: .white.opacity(0.06), location: 0.6), .init(color: look.glow.opacity(0.9 * k), location: 1)]
            : [.init(color: .white.opacity(0.32), location: 0), .init(color: .white.opacity(0.05), location: 0.55),
               .init(color: look.hue.opacity(0.3), location: 1)]
        context.stroke(Path(ellipseIn: square(center, r - width / 2)),
                       with: .linearGradient(Gradient(stops: stops), startPoint: unit(0.15, 0.08), endPoint: unit(0.85, 0.95)),
                       lineWidth: width)
    }

    private static func ellipse(_ context: inout GraphicsContext, _ center: CGPoint, rx: CGFloat, ry: CGFloat, colors: [Color]) {
        var squashed = context
        squashed.translateBy(x: center.x, y: center.y)
        squashed.scaleBy(x: 1, y: ry / rx)
        squashed.fill(Path(ellipseIn: square(.zero, rx)),
                      with: .radialGradient(Gradient(colors: colors), center: .zero, startRadius: 0, endRadius: rx))
    }

    static func square(_ center: CGPoint, _ radius: CGFloat) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }
}
