import HousekeepingCore
import SwiftUI

/// The map's zoom and reset capsule, top-right. Its own view (M26 P15): it reads the camera, which changes
/// with every drag and zoom frame, so only this capsule re-evaluates then, not the whole map.
struct SphereMapControls: View {
    let stage: SphereStage
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let camera = stage.camera
        HStack(spacing: 0) {
            StageButton(symbol: "minus.magnifyingglass", label: "Zoom Out", enabled: camera.zoom > SphereCamera.zoomRange.lowerBound + 0.01) {
                stage.glide(zoomBy: 1 / 1.3, reduceMotion: reduceMotion)
            }
            StageButton(symbol: "plus.magnifyingglass", label: "Zoom In", enabled: camera.zoom < SphereCamera.zoomRange.upperBound - 0.01) {
                stage.glide(zoomBy: 1.3, reduceMotion: reduceMotion)
            }
            Rectangle().fill(Palette.stroke).frame(width: 1, height: 16)
            StageButton(symbol: "rotate.3d", label: "Reset View", enabled: camera != .resting) {
                stage.glide(reset: true, reduceMotion: reduceMotion)
            }
        }
        .padding(2)
        .glassCapsule()
    }
}

/// "Drag to turn…", bottom-right, hidden while something is hovered. Its own view (M26 P15) so a hover
/// change re-evaluates this line and the caption, not the map.
struct SphereMapHint: View {
    let model: SpaceLensModel
    let stage: SphereStage
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Text("Drag to turn · Scroll to zoom · Double-click a folder to open it")
            .font(TypeScale.caption)
            .foregroundStyle(Palette.tertiary)
            .opacity(model.hovered == nil && !stage.hoveringGroup ? 1 : 0)
            .animation(reduceMotion ? nil : Motion.snappy, value: model.hovered)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// An icon button in the map's glass control capsule.
private struct StageButton: View {
    let symbol: String
    let label: String
    let enabled: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(TypeScale.bodyStrong)
                .frame(width: 32, height: 28)
                .background(Circle().fill(Palette.cream.opacity(hovering && enabled ? 0.10 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Palette.cream : Palette.tertiary)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Fitted projectors by cloud and stage frame (M26 P15): `SphereProjector.fitting` tries 72 orientations of
/// every sphere, and ran in the map's body on every evaluation, and once per frame for the cloud being left
/// during a flight. One per cloud packing and frame size now; a handful are kept for flights back and forth.
@MainActor
final class SphereProjectorCache {
    private struct Key: Hashable {
        let signature: Int
        let frame: CGRect
        let bounds: CGRect
    }

    private var projectors: [Key: SphereProjector] = [:]
    private static let capacity = 8

    func projector(for cloud: SphereCloud, frame: CGRect, orbitBounds: CGRect) -> SphereProjector {
        let key = Key(signature: cloud.signature, frame: frame, bounds: orbitBounds)
        if let cached = projectors[key] { return cached }
        if projectors.count >= Self.capacity { projectors.removeAll(keepingCapacity: true) }
        let projector = SphereProjector.fitting(cloud.spheres, in: frame, orbitBounds: orbitBounds)
        projectors[key] = projector
        return projector
    }
}
