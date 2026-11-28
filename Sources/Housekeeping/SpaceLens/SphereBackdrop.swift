import HousekeepingCore
import SwiftUI

/// What the glass spheres refract: a softly lit well behind the cloud, light pools in the module's hues
/// around it, and a pool of light on the floor beneath. Everything fades out well before the stage's edge: the map
/// stands on the window backdrop, with no panel of its own. When the cloud turns or zooms, the backdrop
/// drifts a little against it (parallax); it never moves on its own.
struct SphereBackdrop: View {
    let place: Place

    private static let key = Color(hex: 0xBDEFF0)
    private static let cool = Color(hex: 0x7AA7E0)

    var body: some View {
        Canvas { context, _ in
            let accent = LensColors.accent
            let reach = place.reach * place.depth
            let at = { (x: CGFloat, y: CGFloat, follow: CGFloat) in
                CGPoint(x: place.focus.x + x * reach + place.drift.dx * follow, y: place.focus.y + y * reach + place.drift.dy * follow)
            }
            pool(&context, at(0, 0, 0.5), reach * 1.3,
                 [.init(color: accent.opacity(0.22), location: 0), .init(color: accent.opacity(0.09), location: 0.45),
                  .init(color: accent.opacity(0), location: 1)])
            pool(&context, at(-0.72, -0.62, 0.7), reach * 0.75, fading: Self.key.opacity(0.16))
            pool(&context, at(0.82, 0.42, 0.7), reach * 0.8, fading: Self.cool.opacity(0.2))
            pool(&context, at(-0.86, 0.62, 0.7), reach * 0.55, fading: Palette.mint.opacity(0.11))
            // Light pooled on the floor under the cloud.
            var floor = context
            let below = at(0, 1.0, 0.4)
            floor.translateBy(x: below.x, y: below.y)
            floor.scaleBy(x: 1, y: 0.2)
            pool(&floor, .zero, reach * 1.05, fading: accent.opacity(0.12))
        }
        .mask {
            EllipticalGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.55),
                                       .init(color: .clear, location: 1)],
                               center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func pool(_ context: inout GraphicsContext, _ center: CGPoint, _ radius: CGFloat, fading color: Color) {
        pool(&context, center, radius, [.init(color: color, location: 0), .init(color: color.opacity(0), location: 1)])
    }

    private func pool(_ context: inout GraphicsContext, _ center: CGPoint, _ radius: CGFloat, _ stops: [Gradient.Stop]) {
        context.fill(Path(ellipseIn: SpherePainter.square(center, radius)),
                     with: .radialGradient(Gradient(stops: stops), center: center, startRadius: 0, endRadius: radius))
    }
}

extension SphereBackdrop {
    /// Where the backdrop sits this frame: the resting cloud's middle and half its frame's shorter side,
    /// and how far the camera has moved it (parallax off with Reduce Motion).
    struct Place: Equatable {
        var focus: CGPoint
        var reach: CGFloat
        var drift = CGVector.zero
        var depth: CGFloat = 1

        init(frame: CGRect, camera: SphereCamera, parallax: Bool) {
            focus = CGPoint(x: frame.midX, y: frame.midY)
            reach = min(frame.width, frame.height) / 2
            guard parallax else { return }
            // Behind the cloud, so further away than it: turning the cloud slides it the other way.
            drift = CGVector(dx: -sin(camera.yaw) * 16, dy: -sin(camera.pitch) * 12)
            depth = CGFloat(pow(camera.zoom, 0.2))
        }
    }
}
