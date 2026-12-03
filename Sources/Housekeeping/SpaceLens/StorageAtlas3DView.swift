import AppKit
import HousekeepingCore
import SceneKit
import SwiftUI

/// Renders proportional extruded 3D glass territories for Storage Atlas using an orthographic SceneKit projection
/// so area strictly matches byte proportions while giving real 3D bevels, elevation relief, and hover lift.
/// Renders on demand (`rendersContinuously = false`) to preserve zero idle GPU cost.
struct StorageAtlas3DScene: NSViewRepresentable {
    struct Territory: Equatable {
        let id: Int32
        let rect: CGRect
        let elevation: CGFloat
        let tint: NSColor
        let variant: Int
        let selected: Bool
        let hovered: Bool
    }

    let canvasSize: CGSize
    let territories: [Territory]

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

        let cameraNode = SCNNode()
        cameraNode.name = "atlas-camera"
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.usesOrthographicProjection = true
        cameraNode.position = SCNVector3(0, 0, 200)
        scene.rootNode.addChildNode(cameraNode)

        // Studio lighting from upper-left key + warm bottom-right caustic bounce
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = NSColor(white: 0.78, alpha: 1)
        ambient.light?.intensity = 520
        scene.rootNode.addChildNode(ambient)

        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .directional
        keyLight.light?.color = NSColor(Palette.champagne)
        keyLight.light?.intensity = 950
        keyLight.eulerAngles = SCNVector3(-0.65, 0.52, 0)
        scene.rootNode.addChildNode(keyLight)

        let fillLight = SCNNode()
        fillLight.light = SCNLight()
        fillLight.light?.type = .omni
        fillLight.light?.color = NSColor(Palette.pool)
        fillLight.light?.intensity = 650
        fillLight.position = SCNVector3(400, -300, 240)
        scene.rootNode.addChildNode(fillLight)

        let rootTerritories = SCNNode()
        rootTerritories.name = "territories"
        scene.rootNode.addChildNode(rootTerritories)

        view.scene = scene
        view.pointOfView = cameraNode
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        guard canvasSize.width > 4, canvasSize.height > 4,
              let scene = view.scene,
              let camera = scene.rootNode.childNode(withName: "atlas-camera", recursively: false),
              let container = scene.rootNode.childNode(withName: "territories", recursively: false) else { return }

        camera.camera?.orthographicScale = Double(canvasSize.height) / 2.0

        container.childNodes.forEach { $0.removeFromParentNode() }

        for territory in territories {
            let group = SCNNode()
            let cx = territory.rect.midX - canvasSize.width / 2.0
            let cy = canvasSize.height / 2.0 - territory.rect.midY
            let lift: CGFloat = territory.hovered ? 6.0 : (territory.selected ? 3.5 : 0.0)
            group.position = SCNVector3(cx, cy, lift)
            group.eulerAngles = SCNVector3(territory.hovered ? -0.05 : 0, 0, 0)

            let minSide = min(territory.rect.width, territory.rect.height)
            let tiers: [(scale: CGFloat, fraction: CGFloat, liftMix: CGFloat)] = minSide >= 44
                ? [(1.00, 0.46, 0.00), (0.82, 0.34, 0.14), (0.62, 0.20, 0.26)]
                : [(1.00, 0.60, 0.00), (0.76, 0.40, 0.16)]

            var zCursor: CGFloat = 0
            for (index, tier) in tiers.enumerated() {
                let depth = max(1.2, territory.elevation * tier.fraction)
                let tierNode = makeTerraceNode(
                    territory: territory,
                    scale: tier.scale,
                    depth: depth,
                    highlightMix: tier.liftMix,
                    isCrown: index == tiers.count - 1
                )
                tierNode.position = SCNVector3(0, 0, zCursor)
                group.addChildNode(tierNode)
                zCursor += depth * 0.82
            }

            if (territory.selected || territory.hovered), minSide >= 20 {
                let rimNode = makeRimNode(territory: territory)
                rimNode.position = SCNVector3(0, 0, max(1.2, territory.elevation * tiers[0].fraction) + 0.4)
                group.addChildNode(rimNode)
            }

            container.addChildNode(group)
        }
    }

    private func makeTerraceNode(
        territory: Territory,
        scale: CGFloat,
        depth: CGFloat,
        highlightMix: CGFloat,
        isCrown: Bool
    ) -> SCNNode {
        let w = territory.rect.width * scale
        let h = territory.rect.height * scale
        let path = organicBezier(width: w, height: h, variant: territory.variant)
        let shape = SCNShape(path: path, extrusionDepth: depth)
        shape.chamferRadius = min(4.5, min(w, h) * 0.08)

        let topTint = territory.tint.blended(withFraction: highlightMix, of: NSColor(Palette.cream)) ?? territory.tint
        let topMat = SCNMaterial()
        topMat.lightingModel = .phong
        topMat.isDoubleSided = true
        topMat.diffuse.contents = topTint.withAlphaComponent(territory.selected ? 0.96 : (isCrown ? 0.92 : 0.84))
        topMat.specular.contents = NSColor.white.withAlphaComponent(isCrown ? 0.82 : 0.55)
        topMat.shininess = isCrown ? 0.75 : 0.50
        topMat.emission.contents = territory.selected
            ? NSColor(Palette.pool).withAlphaComponent(isCrown ? 0.28 : 0.16)
            : (territory.hovered ? NSColor(Palette.cream).withAlphaComponent(0.16) : territory.tint.withAlphaComponent(0.08))

        let sideMat = SCNMaterial()
        sideMat.lightingModel = .phong
        sideMat.isDoubleSided = true
        sideMat.diffuse.contents = territory.tint.blended(withFraction: 0.48, of: NSColor(Palette.backgroundInk)) ?? territory.tint
        sideMat.specular.contents = NSColor.white.withAlphaComponent(0.32)
        sideMat.shininess = 0.40

        shape.materials = [topMat, topMat, sideMat]
        return SCNNode(geometry: shape)
    }

    private func makeRimNode(territory: Territory) -> SCNNode {
        let outer = organicBezier(width: territory.rect.width, height: territory.rect.height, variant: territory.variant)
        let inner = organicBezier(width: territory.rect.width * 0.91, height: territory.rect.height * 0.91, variant: territory.variant).reversed
        outer.append(inner)
        outer.windingRule = .evenOdd

        let rimShape = SCNShape(path: outer, extrusionDepth: 1.4)
        let rimMat = SCNMaterial()
        rimMat.lightingModel = .phong
        rimMat.isDoubleSided = true
        rimMat.diffuse.contents = NSColor(Palette.pool).withAlphaComponent(0.45)
        rimMat.emission.contents = territory.selected
            ? NSColor(Palette.cream).withAlphaComponent(0.85)
            : NSColor(Palette.pool).withAlphaComponent(0.45)
        rimShape.materials = [rimMat, rimMat, rimMat]
        return SCNNode(geometry: rimShape)
    }

    private func organicBezier(width: CGFloat, height: CGFloat, variant: Int) -> NSBezierPath {
        let w = max(8, width)
        let h = max(8, height)
        let ox = -w / 2.0
        let oy = -h / 2.0
        let bend: CGFloat = variant == 0 ? 0.07 : variant == 1 ? -0.05 : 0.02

        func p(_ nx: CGFloat, _ ny: CGFloat) -> NSPoint {
            NSPoint(x: ox + nx * w, y: oy + ny * h)
        }

        let path = NSBezierPath()
        path.move(to: p(0.12, 0.28))
        path.curve(to: p(0.56 + bend, 0.06), controlPoint1: p(0.22, 0.04), controlPoint2: p(0.38, 0.02))
        path.curve(to: p(0.95, 0.42), controlPoint1: p(0.77, 0.06), controlPoint2: p(0.95, 0.19))
        path.curve(to: p(0.72 - bend, 0.91), controlPoint1: p(0.99, 0.69), controlPoint2: p(0.90, 0.87))
        path.curve(to: p(0.14, 0.85), controlPoint1: p(0.53, 0.98), controlPoint2: p(0.29, 0.96))
        path.curve(to: p(0.12, 0.28), controlPoint1: p(0.02, 0.74), controlPoint2: p(0.02, 0.48))
        path.close()
        return path
    }
}
