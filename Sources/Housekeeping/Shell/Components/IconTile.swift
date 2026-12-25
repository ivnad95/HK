import AppKit
import HousekeepingCore
import SceneKit
import SwiftUI

/// A continuous-corner squircle with a top-lit gloss in the accent and a solid rim; the symbol sits in it.
/// The drawing lives in `GlossyIcon`, shared by cards, the sidebar and the header eyebrows.
struct IconTile: View {
    /// A quiet, colourless tile (files, folders, unknown apps).
    static let neutral = Palette.cream.opacity(0.55)

    let symbol: String
    var accent: Color = Palette.cream
    var size: CGFloat = 32
    /// Stronger fill, for the one tile that leads a screen (landing hero, status).
    var prominent = false

    var body: some View {
        GlossyIcon(symbol: symbol, accent: accent, size: size, prominent: prominent)
    }

    /// The inner rim: bright at the top, fading out at the bottom. Shared with `BrandMark`'s disc.
    static func rim<S: InsettableShape>(_ shape: S, accent: Color, size: CGFloat) -> some View {
        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.34), accent.opacity(0.18), .white.opacity(0.04)],
                                          startPoint: .top, endPoint: .bottom), lineWidth: max(0.75, size / 48))
    }
}


/// Shared sculpted glass finish for icons, storage islands and workflow nodes.
/// Keeps the original shape, hit area and data mapping; no animation timer or raster assets.
struct OpticalLandform<S: Shape>: View {
    let shape: S
    let tint: Color
    var depth: CGFloat = 4
    var highlighted = false
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        ZStack {
            if !opaque {
                // The visible side wall: the surface has thickness, and the light does not reach the foot.
                shape.fill(Palette.backgroundInk.opacity(0.85)).offset(y: depth)
                shape.fill(tint.opacity(highlighted ? 0.85 : 0.68)).offset(y: depth * 0.72)
            }
            // The top face: saturated and lit from the upper left, denser at the crown than at the foot.
            if opaque {
                shape.fill(tint.opacity(0.95))
            } else {
                shape.fill(LinearGradient(stops: [
                    .init(color: tint.opacity(highlighted ? 1 : 0.96), location: 0),
                    .init(color: tint.opacity(0.72), location: 0.46),
                    .init(color: tint.opacity(0.92), location: 1)
                ], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            if !opaque {
                shape.fill(RadialGradient(colors: [.white.opacity(highlighted ? 0.56 : 0.42), .white.opacity(0.08), .clear],
                                          center: UnitPoint(x: 0.28, y: 0.16),
                                          startRadius: 0, endRadius: max(70, depth * 24)))
                shape.fill(LinearGradient(colors: [.white.opacity(0.28), .clear], startPoint: .top, endPoint: .center))
                shape.fill(RadialGradient(colors: [tint.opacity(0.68), .clear], center: UnitPoint(x: 0.64, y: 0.96),
                                          startRadius: 0, endRadius: 95))
                // One solid rim: bright where the light enters, dark where it leaves.
                shape.stroke(LinearGradient(colors: [.white.opacity(0.92), tint.opacity(0.38), .black.opacity(0.24)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.6)
                shape.stroke(.white.opacity(0.24), lineWidth: 0.8).scaleEffect(0.92)
            } else {
                shape.stroke(tint.opacity(0.90), lineWidth: 1.5)
            }
        }
        .shadow(color: tint.opacity(opaque ? 0 : (highlighted ? 0.48 : 0.28)), radius: highlighted ? 18 : 10, y: 6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The arc encodes a real fraction only when supplied. Static decorative rings do not imply scan progress.
struct OpticalRing<Content: View>: View {
    var tint: Color
    var fraction: Double? = nil
    var side: CGFloat = 168
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let width = side * 0.105
        let measured = min(1, max(0, fraction ?? 0))
        ZStack {
            Circle().fill(Palette.backgroundInk.opacity(opaque ? 1 : 0.45))
            if !opaque {
                Circle().fill(RadialGradient(colors: [tint.opacity(0.27), .clear],
                                              center: .bottomTrailing, startRadius: 0, endRadius: side * 0.7))
                Circle().stroke(tint.opacity(0.12), lineWidth: width * 1.3).blur(radius: 3)
                Circle().stroke(AngularGradient(colors: [
                    tint.opacity(0.55), .white.opacity(0.92), tint.opacity(0.12),
                    Palette.pool.opacity(0.72), tint.opacity(0.85), tint.opacity(0.65)
                ], center: .center), lineWidth: width)
                if fraction == nil {
                    OpticalThreeDRing(tint: tint)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
                Circle().inset(by: width * 0.65).strokeBorder(.white.opacity(0.33), lineWidth: 0.8)
                Circle().inset(by: width * 0.15).strokeBorder(.white.opacity(0.20), lineWidth: 0.8)
            } else {
                Circle().stroke(Palette.stroke, lineWidth: width)
            }
            if fraction != nil && measured > 0 {
                let arc = Circle().trim(from: 0, to: CGFloat(measured))
                arc.stroke(opaque ? tint.opacity(0.45) : tint.opacity(0.38),
                           style: StrokeStyle(lineWidth: width * 1.02, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(width * 0.15)
                arc.stroke(LinearGradient(colors: [Palette.scanHighlight, tint, Palette.freeAction],
                                          startPoint: .topLeading, endPoint: .bottomTrailing),
                           style: StrokeStyle(lineWidth: width * 0.76, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(width * 0.15)
            }
            content().padding(width * 1.5)
        }
        .padding(width * 0.5)
        .frame(width: side, height: side)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: measured)
    }
}

/// Selected bytes out of measured bytes, not an invented scan percentage. `selected` is what can move as it is
/// (selected minus `held`, the selected items the pre-check says won't move as they are).
struct OpticalResultSummary: View {
    let total: Int64
    let selected: Int64
    let accent: Color
    var held: Int64 = 0

    var body: some View {
        let ratio = total > 0 ? min(1, max(0, Double(selected) / Double(total))) : 0
        VStack(alignment: .leading, spacing: Metrics.gap) {
            HStack(spacing: Metrics.compact) {
                IconTile(symbol: "sparkles", accent: accent, size: 38, prominent: true)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.bytes(selected))
                        .font(TypeScale.display)
                        .monospacedDigit()
                        .rollingNumber(Double(selected))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .foregroundStyle(Palette.cream)
                    Text("Estimated movable")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Estimated movable")
            .accessibilityValue(Format.bytes(selected))

            // Horizontal smoked-teal optical proportion meter (replaces circular ring cliché)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Palette.backgroundInk.opacity(0.65))
                    Capsule()
                        .fill(LinearGradient(
                            colors: [Palette.pool, accent, Palette.mint],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .frame(width: max(ratio > 0 ? 12 : 0, geo.size.width * ratio))
                }
                .overlay(Capsule().strokeBorder(.white.opacity(0.26), lineWidth: 0.8))
            }
            .frame(height: 12)
            .accessibilityHidden(true)

            Divider().opacity(0.24)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: Metrics.control) {
                    metric("Found", bytes: total, symbol: "internaldrive", tint: Palette.auroraWarm)
                    Divider().frame(height: 30)
                    metric("Estimated movable", bytes: selected, symbol: "checkmark.circle", tint: accent)
                    if held > 0 {
                        Divider().frame(height: 30)
                        metric("Won't move as is", bytes: held, symbol: "lock", tint: Palette.warning, width: 104)
                    }
                }
                VStack(alignment: .leading, spacing: Metrics.control) {
                    metric("Found", bytes: total, symbol: "internaldrive", tint: Palette.auroraWarm)
                    metric("Estimated movable", bytes: selected, symbol: "checkmark.circle", tint: accent)
                    if held > 0 {
                        metric("Won't move as is", bytes: held, symbol: "lock", tint: Palette.warning)
                    }
                }
            }
        }
        .padding(Metrics.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Metrics.cardRadius, tint: accent.opacity(0.14), elevation: .raised)
    }

    private func metric(_ title: String, bytes: Int64, symbol: String, tint: Color, width: CGFloat? = nil) -> some View {
        HStack(spacing: Metrics.inset) {
            IconTile(symbol: symbol, accent: tint, size: 32, prominent: true)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(Format.bytes(bytes)).font(TypeScale.bodyStrong).monospacedDigit()
                Text(title).font(TypeScale.caption).foregroundStyle(Palette.secondary)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .frame(minWidth: width, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}



/// A real lit 3D torus for the decorative landing hero only. Measured charts remain planar so
/// perspective cannot misrepresent their areas or values. SceneKit draws a stationary scene;
/// no camera control, repeating animation or continuous render loop is enabled.
@MainActor
private struct OpticalThreeDRing: NSViewRepresentable {
    let tint: Color

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: nil)
        view.backgroundColor = .clear
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X

        let scene = SCNScene()
        scene.background.contents = NSColor.clear

        let torus = SCNTorus(ringRadius: 1.0, pipeRadius: 0.15)
        torus.ringSegmentCount = 64
        torus.pipeSegmentCount = 16
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(tint)
        material.roughness.contents = 0.15
        material.metalness.contents = 0.12
        material.transparency = 0.92
        torus.materials = [material]
        let ring = SCNNode(geometry: torus)
        ring.name = "optical-ring"
        ring.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        scene.rootNode.addChildNode(ring)

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        camera.camera?.orthographicScale = 2.58
        camera.position = SCNVector3(0, 0, 5)
        scene.rootNode.addChildNode(camera)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = NSColor(white: 0.76, alpha: 1)
        ambient.light?.intensity = 500
        scene.rootNode.addChildNode(ambient)

        func addLight(color: NSColor, intensity: CGFloat, position: SCNVector3) {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = .omni
            node.light?.color = color
            node.light?.intensity = intensity
            node.position = position
            scene.rootNode.addChildNode(node)
        }
        addLight(color: NSColor(white: 1, alpha: 1), intensity: 1100,
                 position: SCNVector3(-2, 3, 4))
        addLight(color: NSColor(red: 0.45, green: 0.76, blue: 0.70, alpha: 1),
                 intensity: 700, position: SCNVector3(2, -2, 3))
        addLight(color: NSColor(red: 1, green: 0.79, blue: 0.68, alpha: 1),
                 intensity: 450, position: SCNVector3(0, -2, -1))

        view.scene = scene
        view.pointOfView = camera
        view.rendersContinuously = false
        view.isPlaying = false
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        view.scene?.rootNode.childNode(withName: "optical-ring", recursively: false)?
            .geometry?.firstMaterial?.diffuse.contents = NSColor(tint)
    }
}
