import HousekeepingCore
import SwiftUI

/// The still map: one view per sphere, so each has real glass, crisp text, hover, a context menu,
/// and is a button for VoiceOver (largest first) with the same actions as a list row.
///
/// Each folder sphere's glass stands alone, not in a `GlassEffectContainer`: in a container, the glass
/// of a sphere that breathes on hover (scaled and lifted) was drawn out of register with its own
/// content, a crescent of glass past its rim (M11B log).
struct SphereCloudLayer: View {
    let model: SpaceLensModel
    let frame: SphereFrame
    let click: (SpaceNode) -> Void
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        // M23: the spheres float, like marbles resting on water (`FloatingSphere`: Core Animation moves each
        // sphere's layer, no SwiftUI commit per frame). The tap, menu, help and VoiceOver modifiers sit on a
        // still, clear hit layer underneath, because pointer events pass through the floating hosts. Liquid Glass
        // re-rendering its refraction every frame a sphere moves cost 31–37 % of a core, so the still map paints
        // its glass while it floats (`SphereMapView`). Off with Reduce Motion (plain `SphereView`, real glass).
        // M26 P17: hover is read per sphere (`HoverState`), in the leaves, so one change touches two of them.
        let count = frame.cloud.spheres.count
        ZStack(alignment: .topLeading) {
            ForEach(frame.entries, id: \.disc.id) { entry in
                SphereHitArea(model: model, entry: entry, cloud: frame.cloud, count: count, click: click)
            }
            ZStack(alignment: .topLeading) {
                ForEach(frame.entries, id: \.disc.id) { entry in
                    StillSphere(model: model, entry: entry, reduceMotion: reduceMotion)
                }
            }
            // Re-packed (another viewport shape, or items gone to the Trash and back): the spheres glide
            // to their new places instead of jumping.
            .animation(reduceMotion ? nil : Motion.spring, value: frame.cloud.signature)
            .allowsHitTesting(false)
        }
    }
}

/// What a sphere looks like, floating. Nothing here reacts to the pointer (see `SphereHitArea`).
private struct StillSphere: View {
    let model: SpaceLensModel
    let entry: SphereFrame.Entry
    let reduceMotion: Bool

    var body: some View {
        let disc = entry.disc
        var look = entry.look
        look.isHovered = model.hover.isHovered(disc.id)
        let glint = look.isHovered ? model.glint : nil
        return Group {
            if reduceMotion {
                SphereView(look: look, glint: glint).equatable()
            } else {
                FloatingSphere(look: look, glint: glint, seed: disc.id, reduceMotion: false)
            }
        }
        .frame(width: disc.radius * 2, height: disc.radius * 2)
        .position(disc.center)
        .zIndex(look.isHovered ? 1 : 0)
        .transition(.scale(scale: 0.4).combined(with: .opacity))
        .accessibilityHidden(true)
    }
}

/// The still, clear disc that takes clicks, the menu, the tooltip and VoiceOver for a sphere.
private struct SphereHitArea: View {
    let model: SpaceLensModel
    let entry: SphereFrame.Entry
    let cloud: SphereCloud
    let count: Int
    let click: (SpaceNode) -> Void

    var body: some View {
        let disc = entry.disc
        let hovered = model.hover.isHovered(disc.id)
        let view = Color.clear
            .contentShape(Circle())
            .frame(width: disc.radius * 2, height: disc.radius * 2)
            .position(disc.center)
            .zIndex(hovered ? 1 : 0)
        if let node = entry.node {
            let protection = model.protection(of: node.id)
            let selected = entry.look.isSelected
            view
                .onTapGesture { click(node) }
                .contextMenu { LensNodeMenu(model: model, node: node, protection: protection) }
                .help(help(node, protection: protection))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(node.displayName), \(node.kindLabel), \(Format.bytes(node.size))")
                .accessibilityValue(selected ? "selected" : (protection.map { "locked: \($0.explanation)" } ?? "not selected"))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint(hint(node, protection: protection))
                .accessibilitySortPriority(Double(count - disc.index))
                .accessibilityActions {
                    if protection == nil {
                        Button(selected ? "Deselect" : "Select") { model.toggle(node.id) }
                    }
                    if node.isDirectory, node.status == .complete { Button("Open") { model.open(node.id) } }
                    Button(node.kind == .smallerFiles ? "Open Folder in Finder" : "Reveal in Finder") { model.reveal(node.id) }
                }
        } else {
            view
                .help("\(cloud.groupedCount) smaller items, \(Format.bytes(cloud.groupedSize)). They're all in the list.")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(cloud.groupedCount) smaller items, \(Format.bytes(cloud.groupedSize)), listed next to the map")
                .accessibilitySortPriority(Double(count - disc.index))
        }
    }

    private func hint(_ node: SpaceNode, protection: SpaceLensPolicy.Protection?) -> String {
        let opens = node.isDirectory && node.status == .complete
        switch (protection == nil, opens) {
        case (true, true): return "Selects the folder. Use the Open action to look inside."
        case (true, false): return "Selects the \(node.kindLabel)"
        case (false, true): return "Use the Open action to look inside."
        case (false, false): return ""
        }
    }

    private func help(_ node: SpaceNode, protection: SpaceLensPolicy.Protection?) -> String {
        var lines = ["\(node.displayName) · \(Format.bytes(node.size))"]
        if node.isDirectory { lines.append("\(Int(node.fileCount).formatted()) files · double-click to open") }
        if let protection { lines.append(protection.explanation) }
        return lines.joined(separator: "\n")
    }
}
