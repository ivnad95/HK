import SwiftUI

/// The window's light. A deep teal-green base with coral and mint aurora bands washing through it, a soft horizon
/// glow along the foot, and a vignette that keeps the edges quiet so frosted cards still read as lit objects.
///
/// All static: four radial gradients, two drawn ribbons and one vignette, composited once. Nothing animates while
/// the window is idle (the performance baseline allows no idle timers); the aurora is lit, not moving. The only
/// motion is the one-shot entrance, and it is skipped entirely under Reduce Motion.
struct AuroraBackdrop: View {
    /// The current workspace's primary accent and optional secondary atmosphere.
    let accent: Color
    var atmosphere: WorkspaceAtmosphere? = nil
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var entered = false

    var body: some View {
        let primaryGlow = atmosphere?.primary ?? Palette.auroraCoral
        let secondaryGlow = atmosphere?.secondary ?? Palette.auroraTeal
        let edgeGlow = atmosphere?.edge ?? Palette.auroraWarm
        GeometryReader { geometry in
            let size = geometry.size
            let radius = max(size.width, size.height)
            ZStack {
                LinearGradient(stops: [
                    .init(color: Palette.backgroundTop, location: 0),
                    .init(color: Palette.backgroundBottom, location: 0.44),
                    .init(color: Palette.backgroundDeep, location: 1),
                ], startPoint: .topLeading, endPoint: .bottom)

                if !opaque {
                    glow(primaryGlow, opacity: 0.82, radius: radius * 0.68)
                        .position(x: size.width * 0.94, y: size.height * 0.46)
                    glow(secondaryGlow, opacity: 0.86, radius: radius * 0.72)
                        .position(x: size.width * 0.56, y: size.height * -0.04)
                    glow(accent, opacity: 0.28, radius: radius * 0.48)
                        .position(x: size.width * 0.52, y: size.height * 1.02)
                    glow(edgeGlow, opacity: 0.68, radius: radius * 0.62)
                        .position(x: size.width * 0.14, y: size.height * 0.96)

                    GlassNoise.fill(Rectangle(), opacity: 0.024)
                }

                RadialGradient(colors: [.clear, Palette.backgroundInk.opacity(opaque ? 0.62 : 0.30)],
                               center: .center, startRadius: radius * 0.30, endRadius: radius * 0.94)
                    .blendMode(.multiply)
                    .allowsHitTesting(false)
            }
            .scaleEffect(entered && !reduceMotion ? 1 : 1.02)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.9), value: entered)
            .animation(reduceMotion ? nil : Motion.screen, value: accent)
            .onAppear { entered = true }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func glow(_ colour: Color, opacity: Double, radius: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(stops: [
                .init(color: colour.opacity(opacity), location: 0),
                .init(color: colour.opacity(opacity * 0.48), location: 0.42),
                .init(color: colour.opacity(0), location: 1),
            ], center: .center, startRadius: 0, endRadius: radius))
            .frame(width: radius * 2, height: radius * 2)
    }

    /// Two long curved bands of transmitted light plus a specular optical seam.
    private func ribbons(_ size: CGSize, primary: Color, secondary: Color, edge: Color) -> some View {
        Canvas { context, canvas in
            let w = canvas.width, h = canvas.height
            var coral = Path()
            coral.move(to: CGPoint(x: w * 0.42, y: -h * 0.08))
            coral.addCurve(to: CGPoint(x: w * 1.06, y: h * 0.62),
                           control1: CGPoint(x: w * 0.92, y: h * 0.02),
                           control2: CGPoint(x: w * 0.76, y: h * 0.40))
            coral.addLine(to: CGPoint(x: w * 1.06, y: h * 0.94))
            coral.addCurve(to: CGPoint(x: w * 0.34, y: h * 0.14),
                           control1: CGPoint(x: w * 0.72, y: h * 0.70),
                           control2: CGPoint(x: w * 0.86, y: h * 0.30))
            coral.closeSubpath()
            context.fill(coral, with: .linearGradient(
                Gradient(colors: [primary.opacity(0.32), edge.opacity(0.14), .clear]),
                startPoint: CGPoint(x: w, y: 0), endPoint: CGPoint(x: w * 0.5, y: h)))

            var teal = Path()
            teal.move(to: CGPoint(x: -w * 0.06, y: h * 0.78))
            teal.addCurve(to: CGPoint(x: w * 0.78, y: -h * 0.04),
                          control1: CGPoint(x: w * 0.30, y: h * 0.94),
                          control2: CGPoint(x: w * 0.48, y: h * 0.20))
            teal.addLine(to: CGPoint(x: w * 0.86, y: h * 0.02))
            teal.addCurve(to: CGPoint(x: -w * 0.02, y: h * 0.96),
                          control1: CGPoint(x: w * 0.54, y: h * 0.26),
                          control2: CGPoint(x: w * 0.34, y: h * 0.98))
            teal.closeSubpath()
            context.fill(teal, with: .linearGradient(
                Gradient(colors: [.clear, secondary.opacity(0.30), secondary.opacity(0.08)]),
                startPoint: CGPoint(x: w * 0.2, y: h), endPoint: CGPoint(x: w * 0.9, y: 0)))

            var seam = Path()
            seam.move(to: CGPoint(x: -w * 0.05, y: h * 0.62))
            seam.addCurve(to: CGPoint(x: w * 1.05, y: h * 0.10),
                          control1: CGPoint(x: w * 0.36, y: h * 0.86),
                          control2: CGPoint(x: w * 0.62, y: h * -0.06))
            context.stroke(seam, with: .linearGradient(
                Gradient(colors: [.clear, Palette.cream.opacity(0.26), edge.opacity(0.28), .clear]),
                startPoint: CGPoint(x: 0, y: h), endPoint: CGPoint(x: w, y: 0)), lineWidth: 1.2)
        }
        .allowsHitTesting(false)
    }
}
