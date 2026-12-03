import HousekeepingCore
import SwiftUI

/// Bespoke layered optical glass emblems for each HouseKeeper workspace utility.
/// Uses layered translucent vector geometry, directional specular rims, and internal caustics.
struct OpticalUtilityEmblem: View {
    enum Kind {
        case cleanup, clutter, performance, protection, applications, atlas, studio, recovery
    }

    let kind: Kind
    let accent: Color
    var size: CGFloat = 52
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        ZStack {
            Canvas { context, canvasSize in
                let w = canvasSize.width
                let h = canvasSize.height
                let rect = CGRect(x: w * 0.12, y: h * 0.12, width: w * 0.76, height: h * 0.76)

                switch kind {
                case .cleanup:
                    drawPrismVanes(context: context, rect: rect)
                case .clutter:
                    drawDiscPlatters(context: context, rect: rect)
                case .performance:
                    drawTurbineArcs(context: context, rect: rect)
                case .protection:
                    drawFacetedShield(context: context, rect: rect)
                case .applications:
                    drawLayeredCube(context: context, rect: rect)
                case .atlas:
                    drawTopographicIsland(context: context, rect: rect)
                case .studio:
                    drawMonolithLayers(context: context, rect: rect)
                case .recovery:
                    drawOrbitRing(context: context, rect: rect)
                }
            }
            .frame(width: size, height: size)

            Image(systemName: symbolName)
                .font(.system(size: size * 0.33, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: [.white, Palette.champagne.opacity(0.90)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var symbolName: String {
        switch kind {
        case .cleanup: "leaf.fill"
        case .clutter: "doc.on.doc.fill"
        case .performance: "gauge.with.dots.needle.67percent"
        case .protection: "lock.shield.fill"
        case .applications: "square.grid.2x2.fill"
        case .atlas: "map.fill"
        case .studio: "square.stack.3d.up.fill"
        case .recovery: "arrow.uturn.backward.circle.fill"
        }
    }

    private var baseOpacity: Double { opaque ? 0.92 : 0.78 }

    private func specularRim(in rect: CGRect) -> GraphicsContext.Shading {
        .linearGradient(
            Gradient(colors: [.white.opacity(0.88), Palette.champagne.opacity(0.36), .white.opacity(0.10)]),
            startPoint: CGPoint(x: rect.minX, y: rect.minY),
            endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
        )
    }

    private func drawPrismVanes(context: GraphicsContext, rect: CGRect) {
        let angles: [Double] = [-10, -2, 6]
        for (index, degrees) in angles.enumerated() {
            let frac = CGFloat(index) / 2
            let layerRect = rect.insetBy(dx: (1 - frac) * rect.width * 0.08, dy: rect.height * 0.14)
                .offsetBy(dx: CGFloat(index - 1) * 2.2, dy: (frac - 0.5) * rect.height * 0.24)
            let path = RoundedRectangle(cornerRadius: rect.width * 0.22, style: .continuous).path(in: layerRect)
            var layer = context
            let center = CGPoint(x: layerRect.midX, y: layerRect.midY)
            layer.translateBy(x: center.x, y: center.y)
            layer.rotate(by: .degrees(degrees))
            layer.translateBy(x: -center.x, y: -center.y)
            layer.fill(path, with: .linearGradient(
                Gradient(colors: [accent.opacity(0.38 + frac * 0.44), Palette.backgroundInk.opacity(baseOpacity)]),
                startPoint: layerRect.origin, endPoint: CGPoint(x: layerRect.maxX, y: layerRect.maxY)
            ))
            layer.stroke(path, with: specularRim(in: layerRect), lineWidth: index == 2 ? 1.25 : 0.9)
        }
    }

    private func drawDiscPlatters(context: GraphicsContext, rect: CGRect) {
        for idx in 0..<3 {
            let yOffset = CGFloat(idx - 1) * rect.height * 0.20
            let platter = CGRect(x: rect.minX + CGFloat(2 - idx) * 1.2,
                                 y: rect.midY - rect.height * 0.20 + yOffset,
                                 width: rect.width - CGFloat(2 - idx) * 2.4,
                                 height: rect.height * 0.40)
            let p = Path(ellipseIn: platter)
            context.fill(p, with: .linearGradient(
                Gradient(colors: [accent.opacity(0.84 - Double(idx) * 0.16), Palette.backgroundInk.opacity(baseOpacity)]),
                startPoint: platter.origin, endPoint: CGPoint(x: platter.maxX, y: platter.maxY)
            ))
            context.stroke(p, with: specularRim(in: platter), lineWidth: 1.05)

            let inner = platter.insetBy(dx: platter.width * 0.28, dy: platter.height * 0.30)
            context.stroke(Path(ellipseIn: inner), with: .color(.white.opacity(0.28)), lineWidth: 0.75)
        }
    }

    private func drawTurbineArcs(context: GraphicsContext, rect: CGRect) {
        let outer = Path(ellipseIn: rect)
        context.fill(outer, with: .linearGradient(
            Gradient(colors: [accent.opacity(0.68), Palette.backgroundInk.opacity(baseOpacity)]),
            startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
        ))

        let center = CGPoint(x: rect.midX, y: rect.midY)
        let bladeRadius = rect.width * 0.36
        for idx in 0..<3 {
            let startAngle = Angle.degrees(Double(idx) * 120 - 65)
            let endAngle = Angle.degrees(Double(idx) * 120 + 18)
            var arc = Path()
            arc.addArc(center: center, radius: bladeRadius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
            context.stroke(arc, with: .color(.white.opacity(0.38)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        }

        var bezel = Path()
        bezel.addArc(center: center, radius: rect.width * 0.46,
                     startAngle: .degrees(145), endAngle: .degrees(35), clockwise: false)
        context.stroke(bezel, with: .linearGradient(
            Gradient(colors: [accent, Palette.champagne.opacity(0.85)]),
            startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
        ), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        context.stroke(outer, with: specularRim(in: rect), lineWidth: 1.2)
    }

    private func drawFacetedShield(context: GraphicsContext, rect: CGRect) {
        let shield = shieldPath(in: rect)
        context.fill(shield, with: .linearGradient(
            Gradient(colors: [accent.opacity(0.86), Palette.backgroundInk.opacity(baseOpacity)]),
            startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
        ))

        // Left-facet caustic half for sculpted optical depth
        var leftFacet = Path()
        leftFacet.move(to: CGPoint(x: rect.midX, y: rect.minY))
        leftFacet.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        leftFacet.addCurve(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.22),
                           control1: CGPoint(x: rect.midX - rect.width * 0.2, y: rect.maxY - rect.height * 0.08),
                           control2: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.68))
        leftFacet.closeSubpath()
        context.fill(leftFacet, with: .color(.white.opacity(0.12)))

        let inner = shieldPath(in: rect.insetBy(dx: rect.width * 0.11, dy: rect.height * 0.11))
        context.stroke(inner, with: .color(.white.opacity(0.30)), lineWidth: 0.8)
        context.stroke(shield, with: specularRim(in: rect), lineWidth: 1.25)
    }

    private func shieldPath(in rect: CGRect) -> Path {
        var shield = Path()
        shield.move(to: CGPoint(x: rect.midX, y: rect.minY))
        shield.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.22))
        shield.addCurve(to: CGPoint(x: rect.midX, y: rect.maxY),
                        control1: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.68),
                        control2: CGPoint(x: rect.midX + rect.width * 0.2, y: rect.maxY - rect.height * 0.08))
        shield.addCurve(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.22),
                        control1: CGPoint(x: rect.midX - rect.width * 0.2, y: rect.maxY - rect.height * 0.08),
                        control2: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.68))
        shield.closeSubpath()
        return shield
    }

    private func drawLayeredCube(context: GraphicsContext, rect: CGRect) {
        let backRect = rect.insetBy(dx: 2, dy: 2).offsetBy(dx: 3.5, dy: -3.5)
        let back = RoundedRectangle(cornerRadius: rect.width * 0.22, style: .continuous).path(in: backRect)
        context.fill(back, with: .color(accent.opacity(0.28)))
        context.stroke(back, with: .color(.white.opacity(0.32)), lineWidth: 0.9)

        let frontRect = rect.insetBy(dx: 2, dy: 2).offsetBy(dx: -1.5, dy: 1.5)
        let front = RoundedRectangle(cornerRadius: rect.width * 0.24, style: .continuous).path(in: frontRect)
        context.fill(front, with: .linearGradient(
            Gradient(colors: [accent.opacity(0.88), Palette.backgroundInk.opacity(baseOpacity)]),
            startPoint: frontRect.origin, endPoint: CGPoint(x: frontRect.maxX, y: frontRect.maxY)
        ))

        let cellSize = (frontRect.width - 14) / 2
        for row in 0..<2 {
            for col in 0..<2 {
                let cell = CGRect(x: frontRect.minX + 5 + CGFloat(col) * (cellSize + 4),
                                  y: frontRect.minY + 5 + CGFloat(row) * (cellSize + 4),
                                  width: cellSize, height: cellSize)
                let tile = RoundedRectangle(cornerRadius: cellSize * 0.28, style: .continuous).path(in: cell)
                context.fill(tile, with: .color(.white.opacity((row + col).isMultiple(of: 2) ? 0.14 : 0.07)))
            }
        }
        context.stroke(front, with: specularRim(in: frontRect), lineWidth: 1.2)
    }

    private func drawTopographicIsland(context: GraphicsContext, rect: CGRect) {
        let offsets: [(dx: CGFloat, dy: CGFloat)] = [(0, 0), (-1.5, -1.2), (-2.5, -2.0)]
        for step in 0..<3 {
            let inset = CGFloat(step) * rect.width * 0.13
            let r = rect.insetBy(dx: inset, dy: inset * 1.06)
                .offsetBy(dx: offsets[step].dx, dy: offsets[step].dy)
            let p = Path(ellipseIn: r)
            context.fill(p, with: .linearGradient(
                Gradient(colors: [accent.opacity(0.30 + Double(step) * 0.22), Palette.backgroundInk.opacity(baseOpacity - 0.12)]),
                startPoint: r.origin, endPoint: CGPoint(x: r.maxX, y: r.maxY)
            ))
            context.stroke(p, with: step == 0 ? specularRim(in: r) : .color(.white.opacity(0.38 + Double(step) * 0.16)),
                           lineWidth: step == 0 ? 1.2 : 0.85)
        }
    }

    private func drawMonolithLayers(context: GraphicsContext, rect: CGRect) {
        for tier in 0..<3 {
            let yShift = CGFloat(1 - tier) * rect.height * 0.17
            let plateRect = CGRect(x: rect.minX + rect.width * 0.08,
                                   y: rect.midY - rect.height * 0.20 + yShift,
                                   width: rect.width * 0.84,
                                   height: rect.height * 0.40)
            var diamond = Path()
            diamond.move(to: CGPoint(x: plateRect.midX, y: plateRect.minY))
            diamond.addLine(to: CGPoint(x: plateRect.maxX, y: plateRect.midY))
            diamond.addLine(to: CGPoint(x: plateRect.midX, y: plateRect.maxY))
            diamond.addLine(to: CGPoint(x: plateRect.minX, y: plateRect.midY))
            diamond.closeSubpath()

            context.fill(diamond, with: .linearGradient(
                Gradient(colors: [accent.opacity(0.34 + Double(tier) * 0.24), Palette.backgroundInk.opacity(baseOpacity)]),
                startPoint: plateRect.origin, endPoint: CGPoint(x: plateRect.maxX, y: plateRect.maxY)
            ))
            context.stroke(diamond, with: specularRim(in: plateRect), lineWidth: tier == 2 ? 1.25 : 0.9)
        }
    }

    private func drawOrbitRing(context: GraphicsContext, rect: CGRect) {
        let coreRect = rect.insetBy(dx: rect.width * 0.16, dy: rect.height * 0.16)
        let core = Path(ellipseIn: coreRect)
        context.fill(core, with: .linearGradient(
            Gradient(colors: [accent.opacity(0.42), Palette.backgroundInk.opacity(baseOpacity)]),
            startPoint: coreRect.origin, endPoint: CGPoint(x: coreRect.maxX, y: coreRect.maxY)
        ))
        context.stroke(core, with: specularRim(in: coreRect), lineWidth: 1.0)

        let center = CGPoint(x: rect.midX, y: rect.midY)
        var track = Path()
        track.addEllipse(in: rect.insetBy(dx: 2, dy: 2))
        context.stroke(track, with: .color(.white.opacity(0.14)), lineWidth: 3.5)

        var arc = Path()
        arc.addArc(center: center, radius: rect.width * 0.46,
                   startAngle: .degrees(-135), endAngle: .degrees(145), clockwise: false)
        context.stroke(arc, with: .linearGradient(
            Gradient(colors: [Palette.champagne.opacity(0.95), accent, accent.opacity(0.28)]),
            startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
        ), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
    }
}
