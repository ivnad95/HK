import AppKit
import HousekeepingCore
import SwiftUI

/// The current folder as spheres in 3D space: volume follows size, the largest in the middle.
/// Drag to turn the cloud, scroll or pinch to zoom, click to select, double-click a folder to fly
/// into it. Folder spheres are Liquid Glass, so the map stands on the window backdrop (no glass
/// panel behind it: never glass on glass).
struct SphereMapView: View {
    let model: SpaceLensModel
    let tree: SpaceTree
    @State private var stage = SphereStage()
    @State private var scrollMonitor: Any?
    /// The first click of a possible double-click, and the selection before it.
    @State private var pendingClick: (id: Int32, before: SpaceSelection)?
    @State private var projectors = SphereProjectorCache()
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    /// Room around the cloud: the controls sit top-right, the hover caption bottom-left.
    static let insets = EdgeInsets(top: 22, leading: 22, bottom: 44, trailing: 22)

    var body: some View {
        let folder = tree[model.current]
        let visible = model.children(of: model.current).filter { $0.size > 0 }
        let tooSmall = folder.size < SpaceLensModel.minimumMapSize || visible.isEmpty
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .bottomLeading) {
                if tooSmall {
                    SphereMapEmptyState(model: model, tree: tree, folder: folder)
                        .frame(width: size.width, height: size.height)
                        .reviewPanel()
                        .transition(.blurFade)
                } else {
                    SphereMapSummary(model: model, folder: folder, visible: visible)
                    cloudStage(size)
                    SphereMapControls(stage: stage)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(10)
                    SphereMapHint(model: model, stage: stage)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, 16)
                        .padding(.bottom, 14)
                }
                SphereHoverCaption(model: model, tree: tree, stage: stage, hidden: tooSmall)
            }
        }
        .onChange(of: model.current) { previous, current in
            guard previous != current else { return }
            pendingClick = nil
            hoverGroup(false)
            model.glint.tilt = .zero
            stage.folderChanged(from: previous, to: current, tree: tree,
                                cloudOf: { model.cloud(of: $0, aspect: stage.aspect) }, reduceMotion: reduceMotion)
        }
        .onChange(of: model.selection) { old, new in
            guard old != new, !stage.isFlying else { return }
            let added = new.ids.subtracting(old.ids)
            if let targetID = added.first,
               let sphere = model.cloud(of: model.current, aspect: stage.aspect).sphereOrGroup(targetID) {
                stage.focus(on: sphere, reduceMotion: reduceMotion)
            } else if new.isEmpty {
                stage.unfocus(reduceMotion: reduceMotion)
            }
        }
        .onAppear {
            stage.appear(reduceMotion: reduceMotion)
            installScrollZoom()
        }
        .onDisappear {
            if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
            scrollMonitor = nil
            pendingClick = nil
            hoverGroup(false)
            model.glint.tilt = .zero
            stage.suspend()
        }
#if HOUSEKEEPER_DEV
        .onChange(of: model.autopilotBench) { _, run in
            if run > 0 { SphereOrbitBench.start(stage: stage) }
        }
#endif
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Space map")
    }

    // MARK: Stage

    private func cloudStage(_ size: CGSize) -> some View {
        let frame = CGRect(x: Self.insets.leading, y: Self.insets.top,
                           width: max(1, size.width - Self.insets.leading - Self.insets.trailing),
                           height: max(1, size.height - Self.insets.top - Self.insets.bottom))
        let aspect = frame.width / frame.height
        let cloud = model.cloud(of: model.current, aspect: aspect)
        // At rest the cloud fills `frame`; turned, it may use the margins but stays on the stage.
        let stageBounds = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
        let projector = projectors.projector(for: cloud, frame: frame, orbitBounds: stageBounds)
        // Real glass only while the map is still and the spheres don't float (Reduce Motion); gradient-shaded
        // spheres while it moves or floats (see M9L log and `SphereFloat`, M23).
        let liquid = GlassSupport.isLiquid && ((!stage.isMoving && reduceMotion) || stage.keepsGlassWhileMoving)
        let moving = stage.isMoving && !stage.keepsGlassWhileMoving
        // Read here, not in the timeline's closure: once the timeline pauses, the closure isn't run again
        // for state it read itself, and the canvas would stay frozen part-way through its fade.
        let fading = !moving && !stage.isMoving && stage.restedAt != nil && !reduceMotion
        return TimelineView(.animation(minimumInterval: nil, paused: !stage.isAnimating)) { context in
            let now = stage.frame(at: context.date)
            let place = SphereBackdrop.Place(frame: frame, camera: now.camera, parallax: !reduceMotion)
            ZStack {
                SphereBackdrop(place: place)
                if let outgoing = now.outgoing {
                    let previous = model.cloud(of: outgoing.folder, aspect: aspect)
                    let pose = SphereFrame.Pose(camera: outgoing.camera, bloom: outgoing.bloom, nearFade: true,
                                                focus: outgoing.focus, labels: outgoing.labels)
                    SphereCanvasLayer(frame: SphereFrame(model: model, cloud: previous,
                                                         projector: projectors.projector(for: previous, frame: frame,
                                                                                         orbitBounds: stageBounds),
                                                         pose: pose, hoveringGroup: false))
                        .opacity(outgoing.opacity)
                }
                let pose = SphereFrame.Pose(camera: now.camera, bloom: now.bloom, nearFade: now.nearFade, liquid: liquid)
                let current = SphereFrame(model: model, cloud: cloud, projector: projector, pose: pose,
                                          hoveringGroup: stage.hoveringGroup)
                // Moving: one canvas keeps the frame rate. Still: one view per sphere (glass, text,
                // VoiceOver), in place at once, while the canvas fades out on top of it.
                if !moving {
                    SphereCloudLayer(model: model, frame: current, click: click)
                        .opacity(now.opacity)
                }
                if moving || fading {
                    SphereCanvasLayer(frame: current)
                        .opacity(now.opacity * (moving ? 1 : stage.canvasOpacity(at: context.date)))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Palette.cream.opacity(0.35), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(orbit)
        .simultaneousGesture(MagnifyGesture()
            .onChanged { stage.magnify($0.magnification) }
            .onEnded { _ in stage.endMagnify() })
        .onContinuousHover(coordinateSpace: .local) { phase in hover(phase, cloud: cloud, projector: projector) }
        .onChange(of: aspect, initial: true) { _, aspect in stage.aspect = aspect }
    }

    private var orbit: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if !stage.isDragging { clearHover() }
                stage.drag(by: value.translation)
            }
            .onEnded { value in stage.endDrag(velocity: value.velocity, reduceMotion: reduceMotion) }
    }

    // MARK: Pointer

    private func hover(_ phase: HoverPhase, cloud: SphereCloud, projector: SphereProjector) {
        switch phase {
        case .active(let point):
            stage.pointerInside = true
            guard !stage.isDragging, !stage.isFlying else { return }
#if HOUSEKEEPER_DEV
            guard !model.autopilotHoldsHover else { return } // screenshots: the real pointer may rest here
#endif
            let discs = projector.project(cloud.spheres, camera: stage.frame(at: Date()).camera)
            let disc = SphereProjector.hitTest(point, in: discs)
            let group = disc?.id == SphereLayout.groupID
            let node = group ? nil : disc?.id
            hoverGroup(group)
            if model.hovered != node { Motion.perform(reduceMotion, Motion.snappy) { model.hovered = node } }
            if let disc, !reduceMotion { lean(towards: point, over: disc) }
        case .ended:
            stage.pointerInside = false
#if HOUSEKEEPER_DEV
            guard !model.autopilotHoldsHover else { return }
#endif
            clearHover()
        }
    }

    /// The hovered sphere's highlight leans towards the pointer (−1…1 across the sphere each way).
    private func lean(towards point: CGPoint, over disc: ProjectedSphere) {
        var tilt = CGVector(dx: (point.x - disc.center.x) / max(1, disc.radius), dy: (point.y - disc.center.y) / max(1, disc.radius))
        let length = (tilt.dx * tilt.dx + tilt.dy * tilt.dy).squareRoot()
        if length > 1 { tilt = CGVector(dx: tilt.dx / length, dy: tilt.dy / length) }
        let now = model.glint.tilt
        if abs(now.dx - tilt.dx) + abs(now.dy - tilt.dy) > 0.02 { model.glint.tilt = tilt }
    }

    /// The "N smaller items" sphere isn't a node: the stage (caption, hint) and its own flag both follow it.
    private func hoverGroup(_ hovering: Bool) {
        if stage.hoveringGroup != hovering { stage.hoveringGroup = hovering }
        model.hover.group = hovering
    }

    private func clearHover() {
        hoverGroup(false)
        model.glint.tilt = .zero
        if let hovered = model.hovered, !tree.isGone(hovered), tree.parent(of: hovered) == model.current {
            Motion.perform(reduceMotion, Motion.snappy) { model.hovered = nil }
        }
    }

    /// Click selects (same rules as the list); a double-click on a folder flies into it and undoes
    /// what its first click did to the selection. `onChange(of: model.selection)` drives `stage.focus`.
    private func click(_ node: SpaceNode) {
        if PointerClicks.current >= 2 {
            guard node.isDirectory, node.status == .complete else { return }
            if let pending = pendingClick, pending.id == node.id { model.selection = pending.before }
            pendingClick = nil
            model.open(node.id)
            return
        }
        pendingClick = (node.id, model.selection)
        guard model.protection(of: node.id) == nil else { return }
        Motion.perform(reduceMotion, Motion.snappy) { model.toggle(node.id) }
    }

    /// Scroll-wheel and two-finger scroll zoom while the pointer is over the map.
    private func installScrollZoom() {
        guard scrollMonitor == nil else { return }
        let stage = stage
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let delta = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.006 : 0.08)
            let used = MainActor.assumeIsolated {
                guard stage.pointerInside, delta != 0 else { return false }
                stage.zoom(by: exp(delta))
                return true
            }
            return used ? nil : event
        }
    }
}
