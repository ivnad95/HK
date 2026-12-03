import AppKit
import SceneKit
import SwiftUI

/// Realistic 3D MacBook Pro with sculpted aluminum unibody, chiclet keyboard deck, camera-notch Liquid Retina
/// display, and a clickable hinge that smoothly opens and closes.
struct HomeMacScene3D: View {
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var isClosed = false
    @State private var orbitYaw: Double = 0
    @State private var orbitPitch: Double = 0
    @State private var dragStart: (yaw: Double, pitch: Double)?

    var body: some View {
        let isOpaque = opaque || GlassSupport.forceOpaque
        ZStack {
            if isOpaque {
                HomeMacIllustration()
            } else {
                HomeMacSCNRepresentable(
                    isClosed: isClosed,
                    orbitYaw: orbitYaw,
                    orbitPitch: orbitPitch,
                    isDragging: dragStart != nil,
                    reduceMotion: reduceMotion
                )
                .allowsHitTesting(false)
                .contentShape(Rectangle())
                .onTapGesture {
                    Haptic.beat()
                    isClosed.toggle()
                }
                .gesture(
                    DragGesture(minimumDistance: 3)
                        .onChanged { value in
                            let start = dragStart ?? (orbitYaw, orbitPitch)
                            if dragStart == nil { dragStart = start }
                            orbitYaw = min(0.52, max(-0.52, start.yaw + value.translation.width * 0.0045))
                            orbitPitch = min(0.24, max(-0.24, start.pitch + value.translation.height * 0.0035))
                        }
                        .onEnded { _ in
                            dragStart = nil
                            Haptic.tick()
                        }
                )
            }
        }
        .accessibilityHidden(true)
    }
}

@MainActor
private struct HomeMacSCNRepresentable: NSViewRepresentable {
    let isClosed: Bool
    let orbitYaw: Double
    let orbitPitch: Double
    let isDragging: Bool
    let reduceMotion: Bool

    final class Coordinator {
        weak var rigNode: SCNNode?
        weak var lidPivotNode: SCNNode?
        weak var screenMaterial: SCNMaterial?
        weak var deckMaterial: SCNMaterial?
        var entered = false
        var lastClosed = false
        var lastYaw: Double = 0
        var lastPitch: Double = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: nil)
        view.backgroundColor = .clear
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = false
        view.isPlaying = false

        let scene = SCNScene()
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = makeStudioEnvironment()
        scene.lightingEnvironment.intensity = 0.40

        let rig = SCNNode()
        rig.name = "mac-rig"
        context.coordinator.rigNode = rig
        scene.rootNode.addChildNode(rig)

        // Anodized Space-Black / Dark Titanium aluminum unibody
        let aluminumMat = SCNMaterial()
        aluminumMat.lightingModel = .physicallyBased
        aluminumMat.diffuse.contents = NSColor(calibratedRed: 0.14, green: 0.16, blue: 0.19, alpha: 1.0)
        aluminumMat.metalness.contents = 0.78
        aluminumMat.roughness.contents = 0.30

        let baseGeo = SCNBox(width: 2.40, height: 0.048, length: 1.62, chamferRadius: 0.018)
        baseGeo.materials = [aluminumMat]
        let baseNode = SCNNode(geometry: baseGeo)
        baseNode.position = SCNVector3(0, -0.56, 0.26)
        rig.addChildNode(baseNode)

        // Subtle optical floor shadow disc grounding the chassis on the glass stage
        let shadowPlane = SCNPlane(width: 3.16, height: 2.28)
        let shadowMat = SCNMaterial()
        shadowMat.lightingModel = .constant
        shadowMat.diffuse.contents = makeFloorShadowTexture()
        shadowMat.writesToDepthBuffer = false
        shadowMat.readsFromDepthBuffer = true
        shadowPlane.materials = [shadowMat]
        let shadowNode = SCNNode(geometry: shadowPlane)
        shadowNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        shadowNode.position = SCNVector3(0, -0.587, 0.26)
        shadowNode.renderingOrder = -1
        rig.addChildNode(shadowNode)

        // Front thumb-scoop notch on the lower lip
        let scoopGeo = SCNBox(width: 0.42, height: 0.016, length: 0.06, chamferRadius: 0.006)
        let scoopMat = SCNMaterial()
        scoopMat.lightingModel = .physicallyBased
        scoopMat.diffuse.contents = NSColor(calibratedRed: 0.26, green: 0.28, blue: 0.31, alpha: 1.0)
        scoopMat.metalness.contents = 0.85
        scoopMat.roughness.contents = 0.30
        scoopGeo.materials = [scoopMat]
        let scoopNode = SCNNode(geometry: scoopGeo)
        scoopNode.position = SCNVector3(0, -0.541, 1.045)
        rig.addChildNode(scoopNode)

        // Detailed chiclet keyboard well & Force Touch trackpad mapped onto the top deck
        let deckPlane = SCNPlane(width: 2.30, height: 1.52)
        let deckMat = SCNMaterial()
        deckMat.lightingModel = .physicallyBased
        deckMat.diffuse.contents = makeDeckTexture()
        deckMat.emission.contents = makeDeckBacklightTexture()
        deckMat.emission.intensity = isClosed ? 0.0 : 0.55
        deckMat.roughness.contents = 0.52
        deckMat.metalness.contents = 0.25
        deckPlane.materials = [deckMat]
        context.coordinator.deckMaterial = deckMat
        let deckNode = SCNNode(geometry: deckPlane)
        deckNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        deckNode.position = SCNVector3(0, -0.535, 0.26)
        rig.addChildNode(deckNode)

        // Black anodized clutch hinge barrel at the rear edge
        let hingeGeo = SCNCylinder(radius: 0.018, height: 1.88)
        let hingeMat = SCNMaterial()
        hingeMat.lightingModel = .physicallyBased
        hingeMat.diffuse.contents = NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.10, alpha: 1.0)
        hingeMat.roughness.contents = 0.35
        hingeGeo.materials = [hingeMat]
        let hingeNode = SCNNode(geometry: hingeGeo)
        hingeNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        hingeNode.position = SCNVector3(0, -0.536, -0.545)
        rig.addChildNode(hingeNode)

        // Hinged display lid pivoting around the rear clutch
        let lidPivot = SCNNode()
        lidPivot.position = SCNVector3(0, -0.535, -0.545)
        lidPivot.eulerAngles = SCNVector3(isClosed ? Float.pi / 2 : -0.20, 0, 0)
        context.coordinator.lidPivotNode = lidPivot
        rig.addChildNode(lidPivot)

        let shellGeo = SCNBox(width: 2.39, height: 1.54, length: 0.022, chamferRadius: 0.014)
        shellGeo.materials = [aluminumMat]
        let shellNode = SCNNode(geometry: shellGeo)
        shellNode.position = SCNVector3(0, 0.77, 0)
        lidPivot.addChildNode(shellNode)

        // Ultra-thin black glass display bezel
        let bezelGeo = SCNBox(width: 2.34, height: 1.49, length: 0.005, chamferRadius: 0.012)
        let bezelMat = SCNMaterial()
        bezelMat.lightingModel = .physicallyBased
        bezelMat.diffuse.contents = NSColor(calibratedRed: 0.02, green: 0.025, blue: 0.03, alpha: 1.0)
        bezelMat.roughness.contents = 0.08
        bezelGeo.materials = [bezelMat]
        let bezelNode = SCNNode(geometry: bezelGeo)
        bezelNode.position = SCNVector3(0, 0.77, 0.011)
        lidPivot.addChildNode(bezelNode)

        // Liquid Retina XDR display with camera notch & calm smoked-teal wallpaper
        let screenGeo = SCNPlane(width: 2.26, height: 1.41)
        screenGeo.cornerRadius = 0.024
        let screenMat = SCNMaterial()
        screenMat.lightingModel = .physicallyBased
        let tex = makeScreenTexture()
        screenMat.diffuse.contents = tex
        screenMat.emission.contents = tex
        screenMat.emission.intensity = isClosed ? 0.0 : 0.34
        screenMat.roughness.contents = 0.08
        screenMat.metalness.contents = 0.02
        screenGeo.materials = [screenMat]
        context.coordinator.screenMaterial = screenMat
        let screenNode = SCNNode(geometry: screenGeo)
        screenNode.position = SCNVector3(0, 0.77, 0.014)
        lidPivot.addChildNode(screenNode)

        // Neutral studio camera framing
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 32
        camera.position = SCNVector3(0.24, 0.42, 4.45)
        camera.look(at: SCNVector3(0, 0.06, 0.16))
        scene.rootNode.addChildNode(camera)

        // Balanced neutral studio three-point lighting
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = NSColor(white: 0.65, alpha: 1)
        ambient.light?.intensity = 180
        scene.rootNode.addChildNode(ambient)

        func addLight(intensity: CGFloat, pos: SCNVector3) {
            let n = SCNNode()
            n.light = SCNLight()
            n.light?.type = .omni
            n.light?.color = NSColor(white: 0.95, alpha: 1)
            n.light?.intensity = intensity
            n.position = pos
            scene.rootNode.addChildNode(n)
        }
        addLight(intensity: 360, pos: SCNVector3(-2.4, 3.6, 4.2))
        addLight(intensity: 210, pos: SCNVector3(3.2, 1.4, 3.6))
        addLight(intensity: 190, pos: SCNVector3(0.0, 2.4, -3.4))

        view.scene = scene
        view.pointOfView = camera
        rig.eulerAngles = SCNVector3(0.06 + orbitPitch, -0.10 + orbitYaw, 0)
        context.coordinator.lastClosed = isClosed
        context.coordinator.lastYaw = orbitYaw
        context.coordinator.lastPitch = orbitPitch
        context.coordinator.entered = true
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        guard context.coordinator.entered else { return }
        let hingeChanged = context.coordinator.lastClosed != isClosed
        let orbitChanged = context.coordinator.lastYaw != orbitYaw || context.coordinator.lastPitch != orbitPitch
        guard hingeChanged || orbitChanged else { return }

        context.coordinator.lastClosed = isClosed
        context.coordinator.lastYaw = orbitYaw
        context.coordinator.lastPitch = orbitPitch

        let duration: CFTimeInterval = (reduceMotion || (isDragging && !hingeChanged)) ? 0.0 : (hingeChanged ? 0.48 : 0.26)

        SCNTransaction.begin()
        SCNTransaction.animationDuration = duration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        if let rig = context.coordinator.rigNode {
            rig.eulerAngles = SCNVector3(0.06 + orbitPitch, -0.10 + orbitYaw, 0)
        }
        if let lidPivot = context.coordinator.lidPivotNode {
            lidPivot.eulerAngles = SCNVector3(isClosed ? Float.pi / 2 : -0.20, 0, 0)
        }
        if let screenMat = context.coordinator.screenMaterial {
            screenMat.emission.intensity = isClosed ? 0.0 : 0.34
        }
        if let deckMat = context.coordinator.deckMaterial {
            deckMat.emission.intensity = isClosed ? 0.0 : 0.55
        }
        SCNTransaction.commit()
    }

    private func makeStudioEnvironment() -> NSImage {
        let size = NSSize(width: 256, height: 128)
        return NSImage(size: size, flipped: false) { rect in
            let ctx = NSGraphicsContext.current!.cgContext
            let colors = [
                NSColor(white: 0.42, alpha: 1).cgColor,
                NSColor(white: 0.16, alpha: 1).cgColor,
                NSColor(white: 0.06, alpha: 1).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1.0]) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: rect.height), end: CGPoint(x: 0, y: 0), options: [])
            }
            return true
        }
    }

    private static let deckSize = NSSize(width: 920, height: 608)
    private static let keyboardWell = CGRect(x: 126, y: 52, width: 668, height: 252)

    private func forEachKey(in well: CGRect, _ visit: (_ keyRect: CGRect, _ legend: String, _ isTouchID: Bool) -> Void) {
        let rows = 6
        let keyH: CGFloat = 32
        let gap: CGFloat = 7
        let rowLegends: [[String]] = [
            ["esc", "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12", ""],
            ["~", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "=", "⌫"],
            ["⇥", "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[", "]", "\\"],
            ["⇪", "A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "'", "⏎", ""],
            ["⇧", "Z", "X", "C", "V", "B", "N", "M", ",", ".", "/", "⇧", "", ""],
            ["fn", "⌃", "⌥", "⌘", "", "⌘", "⌥", "◀", "▲", "▶"]
        ]
        for r in 0..<rows {
            let y = well.minY + 12 + CGFloat(r) * (keyH + gap)
            let cols = (r == 5) ? 10 : 14
            var x = well.minX + 12
            let availW = well.width - 24 - CGFloat(cols - 1) * gap
            for c in 0..<cols {
                let isSpace = (r == 5 && c == 4)
                let w = isSpace ? availW * 0.34 : (r == 5 ? (availW * 0.66) / CGFloat(cols - 1) : availW / CGFloat(cols))
                visit(CGRect(x: x, y: y, width: w, height: keyH), rowLegends[r][c], r == 0 && c == 13)
                x += w + gap
            }
        }
    }

    private func legendAttributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        return [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
            .foregroundColor: color,
            .paragraphStyle: style
        ]
    }

    private func makeDeckTexture() -> NSImage {
        NSImage(size: Self.deckSize, flipped: true) { rect in
            let ctx = NSGraphicsContext.current!.cgContext
            // Dark Titanium / Space-Black anodized palmrest
            NSColor(calibratedRed: 0.19, green: 0.21, blue: 0.24, alpha: 1.0).setFill()
            ctx.fill(rect)

            // Speaker grilles left and right of keyboard
            ctx.setFillColor(NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.15, alpha: 0.72).cgColor)
            ctx.fill(CGRect(x: 42, y: 56, width: 62, height: 244))
            ctx.fill(CGRect(x: rect.width - 104, y: 56, width: 62, height: 244))

            // Recessed black keyboard well
            let well = Self.keyboardWell
            let wellPath = CGPath(roundedRect: well, cornerWidth: 12, cornerHeight: 12, transform: nil)
            ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.10, alpha: 1.0).cgColor)
            ctx.addPath(wellPath)
            ctx.fillPath()

            let legendColor = NSColor(calibratedRed: 0.78, green: 0.82, blue: 0.84, alpha: 0.45)
            let attrs = legendAttributes(color: legendColor)
            forEachKey(in: well) { keyRect, legend, isTouchID in
                let keyPath = CGPath(roundedRect: keyRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
                ctx.setFillColor(NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 1.0).cgColor)
                ctx.addPath(keyPath)
                ctx.fillPath()
                ctx.setStrokeColor(NSColor(white: 1, alpha: 0.07).cgColor)
                ctx.setLineWidth(1)
                ctx.addPath(keyPath)
                ctx.strokePath()

                if !legend.isEmpty {
                    let textRect = CGRect(x: keyRect.minX + 2, y: keyRect.midY - 6.5, width: keyRect.width - 4, height: 13)
                    (legend as NSString).draw(in: textRect, withAttributes: attrs)
                } else if isTouchID {
                    let ring = keyRect.insetBy(dx: (keyRect.width - 14) / 2, dy: (keyRect.height - 14) / 2)
                    ctx.setStrokeColor(legendColor.cgColor)
                    ctx.setLineWidth(1.1)
                    ctx.strokeEllipse(in: ring)
                }
            }

            // Force Touch glass trackpad
            let tpRect = CGRect(x: (rect.width - 332) / 2, y: 326, width: 332, height: 224)
            let tpPath = CGPath(roundedRect: tpRect, cornerWidth: 14, cornerHeight: 14, transform: nil)
            ctx.setFillColor(NSColor(calibratedRed: 0.15, green: 0.17, blue: 0.19, alpha: 1.0).cgColor)
            ctx.addPath(tpPath)
            ctx.fillPath()
            ctx.setStrokeColor(NSColor(white: 0.30, alpha: 0.35).cgColor)
            ctx.setLineWidth(1.5)
            ctx.addPath(tpPath)
            ctx.strokePath()
            return true
        }
    }

    private func makeDeckBacklightTexture() -> NSImage {
        NSImage(size: Self.deckSize, flipped: true) { rect in
            let ctx = NSGraphicsContext.current!.cgContext
            NSColor.black.setFill()
            ctx.fill(rect)

            let creamGlow = NSColor(Palette.cream)
            let attrs = legendAttributes(color: creamGlow.withAlphaComponent(0.90))
            forEachKey(in: Self.keyboardWell) { keyRect, legend, isTouchID in
                let keyPath = CGPath(roundedRect: keyRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
                ctx.saveGState()
                ctx.addPath(keyPath)
                ctx.clip()
                ctx.setFillColor(creamGlow.withAlphaComponent(0.06).cgColor)
                ctx.fill(keyRect)
                ctx.setStrokeColor(creamGlow.withAlphaComponent(0.14).cgColor)
                ctx.setLineWidth(1.2)
                ctx.addPath(keyPath)
                ctx.strokePath()
                ctx.restoreGState()

                if !legend.isEmpty {
                    let textRect = CGRect(x: keyRect.minX + 2, y: keyRect.midY - 6.5, width: keyRect.width - 4, height: 13)
                    (legend as NSString).draw(in: textRect, withAttributes: attrs)
                } else if isTouchID {
                    let ring = keyRect.insetBy(dx: (keyRect.width - 14) / 2, dy: (keyRect.height - 14) / 2)
                    ctx.setStrokeColor(creamGlow.withAlphaComponent(0.65).cgColor)
                    ctx.setLineWidth(1.1)
                    ctx.strokeEllipse(in: ring)
                }
            }
            return true
        }
    }

    private func makeFloorShadowTexture() -> NSImage {
        let size = NSSize(width: 256, height: 192)
        return NSImage(size: size, flipped: false) { rect in
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.saveGState()
            let center = CGPoint(x: rect.midX, y: rect.midY)
            ctx.translateBy(x: center.x, y: center.y)
            ctx.scaleBy(x: 1.0, y: rect.height / rect.width)
            let colors = [
                NSColor(calibratedWhite: 0.0, alpha: 0.44).cgColor,
                NSColor(calibratedWhite: 0.0, alpha: 0.18).cgColor,
                NSColor(calibratedWhite: 0.0, alpha: 0.0).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.48, 1.0]) {
                ctx.drawRadialGradient(
                    grad,
                    startCenter: .zero, startRadius: 8,
                    endCenter: .zero, endRadius: rect.width * 0.48,
                    options: []
                )
            }
            ctx.restoreGState()
            return true
        }
    }

    private func makeScreenTexture() -> NSImage {
        let size = NSSize(width: 560, height: 350)
        return NSImage(size: size, flipped: false) { rect in
            let ctx = NSGraphicsContext.current!.cgContext
            // Smoked slate-teal wallpaper matching the landing page app screenshots
            let colors = [
                NSColor(Color(hex: 0x0B1517)).cgColor,
                NSColor(Color(hex: 0x16292A)).cgColor,
                NSColor(Color(hex: 0x223A3A)).cgColor,
                NSColor(Color(hex: 0x2DD4BF)).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.35, 0.72, 1.0]) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: rect.width, y: rect.height), options: [])
            }

            // Layered smoked-teal aurora depth
            ctx.saveGState()
            ctx.translateBy(x: rect.width * 0.24, y: rect.height * 0.18)
            ctx.rotate(by: 18 * .pi / 180)
            ctx.setFillColor(NSColor(Palette.pool).withAlphaComponent(0.26).cgColor)
            ctx.fillEllipse(in: CGRect(x: -rect.width * 0.42, y: -rect.height * 0.30, width: rect.width * 0.84, height: rect.height * 0.60))
            ctx.restoreGState()

            ctx.saveGState()
            ctx.translateBy(x: rect.width * 0.74, y: rect.height * 0.76)
            ctx.rotate(by: -14 * .pi / 180)
            ctx.setFillColor(NSColor(Palette.auroraWarm).withAlphaComponent(0.24).cgColor)
            ctx.fillEllipse(in: CGRect(x: -rect.width * 0.34, y: -rect.height * 0.24, width: rect.width * 0.68, height: rect.height * 0.48))
            ctx.restoreGState()

            // Subtle dark translucent macOS menu bar at top edge alongside the notch
            let menuBarH: CGFloat = 17
            let menuBarY = rect.height - menuBarH
            ctx.setFillColor(NSColor(calibratedRed: 0.04, green: 0.08, blue: 0.09, alpha: 0.58).cgColor)
            ctx.fill(CGRect(x: 0, y: menuBarY, width: rect.width, height: menuBarH))
            ctx.setFillColor(NSColor(Palette.cream).withAlphaComponent(0.10).cgColor)
            ctx.fill(CGRect(x: 0, y: menuBarY, width: rect.width, height: 0.75))

            let menuPillColor = NSColor(Palette.cream).withAlphaComponent(0.45).cgColor
            ctx.setFillColor(menuPillColor)
            var leftX: CGFloat = 14
            for w in [10, 26, 18, 22] as [CGFloat] {
                let pill = CGPath(roundedRect: CGRect(x: leftX, y: menuBarY + 6.5, width: w, height: 4), cornerWidth: 2, cornerHeight: 2, transform: nil)
                ctx.addPath(pill)
                ctx.fillPath()
                leftX += w + 8
            }
            var rightX = rect.width - 14
            for w in [24, 10, 10] as [CGFloat] {
                rightX -= w
                let pill = CGPath(roundedRect: CGRect(x: rightX, y: menuBarY + 6.5, width: w, height: 4), cornerWidth: 2, cornerHeight: 2, transform: nil)
                ctx.addPath(pill)
                ctx.fillPath()
                rightX -= 7
            }

            // MacBook Pro top-center camera notch
            let notchW: CGFloat = 78
            let notchH: CGFloat = 18
            let notchRect = CGRect(x: (rect.width - notchW) / 2, y: rect.height - notchH, width: notchW, height: notchH + 4)
            let notchPath = CGPath(roundedRect: notchRect, cornerWidth: 5, cornerHeight: 5, transform: nil)
            ctx.setFillColor(NSColor(calibratedRed: 0.02, green: 0.025, blue: 0.03, alpha: 1.0).cgColor)
            ctx.addPath(notchPath)
            ctx.fillPath()
            ctx.setFillColor(NSColor(calibratedRed: 0.12, green: 0.22, blue: 0.28, alpha: 1.0).cgColor)
            ctx.fillEllipse(in: CGRect(x: rect.width / 2 - 2.5, y: rect.height - 11, width: 5, height: 5))

            // Crisp cream Apple logo centered on display
            if let symbol = NSImage(systemSymbolName: "apple.logo", accessibilityDescription: nil) {
                let config = NSImage.SymbolConfiguration(pointSize: rect.height * 0.24, weight: .medium)
                let sized = symbol.withSymbolConfiguration(config) ?? symbol
                let tinted = NSImage(size: sized.size, flipped: false) { drawRect in
                    sized.draw(in: drawRect)
                    NSColor(Palette.cream).set()
                    drawRect.fill(using: .sourceAtop)
                    return true
                }
                let logoSize = tinted.size
                let origin = CGPoint(x: (rect.width - logoSize.width) / 2, y: (rect.height - logoSize.height) / 2 + 4)
                tinted.draw(in: CGRect(origin: origin, size: logoSize), from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            // Miniature translucent Dock bar centered at the bottom edge
            let dockW: CGFloat = 166
            let dockH: CGFloat = 20
            let dockRect = CGRect(x: (rect.width - dockW) / 2, y: 10, width: dockW, height: dockH)
            let dockPath = CGPath(roundedRect: dockRect, cornerWidth: 7, cornerHeight: 7, transform: nil)
            ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.14, blue: 0.15, alpha: 0.62).cgColor)
            ctx.addPath(dockPath)
            ctx.fillPath()
            ctx.setStrokeColor(NSColor(Palette.cream).withAlphaComponent(0.22).cgColor)
            ctx.setLineWidth(0.9)
            ctx.addPath(dockPath)
            ctx.strokePath()

            let iconTints: [Color] = [
                Palette.pool, Palette.mint, Palette.cream, Palette.amber,
                Palette.auroraWarm, Palette.sunset, Palette.cream.opacity(0.75)
            ]
            let tileSize: CGFloat = 11
            let tileGap: CGFloat = 8
            let totalTilesW = CGFloat(iconTints.count) * tileSize + CGFloat(iconTints.count - 1) * tileGap
            var tileX = dockRect.midX - totalTilesW / 2
            let tileY = dockRect.midY - tileSize / 2
            for tint in iconTints {
                let tilePath = CGPath(
                    roundedRect: CGRect(x: tileX, y: tileY, width: tileSize, height: tileSize),
                    cornerWidth: 3, cornerHeight: 3, transform: nil
                )
                ctx.setFillColor(NSColor(tint).withAlphaComponent(0.72).cgColor)
                ctx.addPath(tilePath)
                ctx.fillPath()
                tileX += tileSize + tileGap
            }
            return true
        }
    }
}
