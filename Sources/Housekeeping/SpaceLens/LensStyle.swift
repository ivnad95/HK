import HousekeepingCore
import SwiftUI

/// Small visual helpers for Space Lens, in the shared glass language (quiet fills inside glass).

/// A thin size bar that grows to its width when it appears, and glides when the value changes.
struct LensSizeBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 3
    @State private var shown = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let width = max(2, proxy.size.width * min(max(fraction, 0), 1))
            Capsule()
                .fill(LinearGradient(colors: [color.opacity(0.55), color.opacity(0.95)], startPoint: .leading, endPoint: .trailing))
                .frame(width: shown || reduceMotion ? width : 2)
                .elevated(.rest, tint: color)
                .animation(reduceMotion ? nil : Motion.spring, value: fraction)
        }
        .frame(height: height)
        .onAppear { Motion.perform(reduceMotion, Motion.spring.delay(0.08)) { shown = true } }
        .accessibilityHidden(true)
    }
}

/// A row-sized highlight inside a glass panel (hover, focus): the shared `Palette.hover` wash with a hairline of
/// the same colour. Glides when used with `matchedGeometryEffect`.
struct LensRowHighlight: View {
    var fill: Color = Palette.hover

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
        shape.fill(fill).overlay(shape.strokeBorder(fill, lineWidth: 0.5))
            .elevated(.rest)
    }
}

/// Context menu shared by the map and list rows.
struct LensNodeMenu: View {
    let model: SpaceLensModel
    let node: SpaceNode
    let protection: SpaceLensPolicy.Protection?

    var body: some View {
        if node.isDirectory, node.status == .complete {
            Button("Open") { model.open(node.id) }
        }
        if protection == nil {
            Button(model.selection.contains(node.id) ? "Deselect" : "Select") { model.toggle(node.id) }
        } else if let protection {
            Text(protection.explanation)
        }
        Divider()
        Button(node.kind == .smallerFiles ? "Open Folder in Finder" : "Reveal in Finder") { model.reveal(node.id) }
    }
}
