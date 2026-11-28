import HousekeepingCore
import SwiftUI

/// One frame of a folder's cloud: each visible sphere's screen disc and look, far → near.
struct SphereFrame {
    struct Entry {
        let disc: ProjectedSphere
        let look: SphereLook
        let node: SpaceNode?
        /// 0…1: spheres close to the eye fade during flights.
        let fade: Double
    }

    let cloud: SphereCloud
    let entries: [Entry]

    /// How a cloud is shown this frame.
    struct Pose {
        var camera: SphereCamera
        var bloom = 1.0
        /// Fade spheres close to the eye (flights), except `focus`.
        var nearFade = false
        var focus: Int32?
        var labels = true
        var liquid = false
    }

    @MainActor
    init(model: SpaceLensModel, cloud: SphereCloud, projector: SphereProjector, pose: Pose, hoveringGroup: Bool) {
        self.cloud = cloud
        let spheres = pose.bloom == 1 ? cloud.spheres
            : cloud.spheres.enumerated().map { Self.bloomed($1, pose.bloom, index: $0, count: cloud.spheres.count) }
        let discs = projector.project(spheres, camera: pose.camera)
        let near = discs.last?.depth ?? 0
        var entries: [Entry] = []
        entries.reserveCapacity(discs.count)
        for (order, disc) in discs.enumerated() {
            let fade = pose.nearFade && disc.id != pose.focus ? Self.nearness(disc, radius: spheres[disc.index].radius) : 1
            guard fade > 0.01 else { continue }
            let nominal = CGFloat(projector.focal * cloud.spheres[disc.index].radius / SphereCamera.restingDistance)
            // Behind the nearest sphere, as a share of the cloud's diameter: the head-on view barely
            // dims its dome; turned, the far side does.
            let depth = Ease.clamp((disc.depth - near) / 2)
            let covered = !pose.labels || SphereProjector.labelCovered(disc, by: discs[(order + 1)...],
                                                                        minimumRadius: SphereLook.innerLabelRadius)
            var look = SphereLook(body: .group, hue: Palette.cream, radius: disc.radius, nominal: nominal, depth: depth,
                                  labelCovered: covered)
            let node = cloud.nodes[disc.id]
            if let node {
                look.body = switch node.kind {
                case .directory: .glass
                case .file: .frosted
                case .smallerFiles: .group
                }
                look.hue = SphereHues.hue(for: node, rank: disc.index)
                look.glow = SphereHues.glow(look.hue)
                look.isProtected = node.kind != .smallerFiles && model.protection(of: node.id) != nil
                look.isSelected = model.isCovered(node.id)
                look.isHovered = model.hovered == node.id
                look.liquid = pose.liquid && look.body == .glass
            } else {
                look.isHovered = hoveringGroup
            }
            let caption = cloud.captions[disc.index]
            look.title = caption.title
            look.detail = caption.detail
            entries.append(Entry(disc: disc, look: look, node: node, fade: fade))
        }
        self.entries = entries
    }

    /// 1 when the eye is comfortably far from the sphere's surface, 0 when it's about to touch it.
    static func nearness(_ disc: ProjectedSphere, radius: Double) -> Double {
        Ease.clamp((disc.depth - radius - 0.25) / 1.2)
    }

    /// Each sphere's bloom starts this much of the whole bloom after the one before it (spheres are
    /// size-ordered, so the largest leads): ~45 ms in a 0.7 s bloom. The stagger as a whole is capped
    /// at `bloomStaggerSpan`, so a 60-sphere cloud still finishes within the flight.
    static let bloomStep = 0.065
    static let bloomStaggerSpan = 0.6

    /// Gathered towards the centre while the cloud blooms (`bloom` is linear 0…1): sphere `index`'s
    /// own bloom is delayed by the stagger, positions spring out with an overshoot, radii a hair behind.
    /// Run backwards (a cloud gathering) the smallest pulls in first and the largest last.
    private static func bloomed(_ sphere: SphereLayout.Sphere, _ bloom: Double, index: Int, count: Int) -> SphereLayout.Sphere {
        let last = Double(max(1, count - 1))
        let step = min(bloomStep, bloomStaggerSpan / last)
        let own = Ease.clamp((bloom - Double(index) * step) / (1 - last * step))
        var copy = sphere
        copy.center = sphere.center * Ease.outBack(own)
        copy.radius = sphere.radius * max(0.01, 0.3 + 0.7 * Ease.out(Ease.clamp((own - 0.08) / 0.92)))
        return copy
    }
}

/// The moving map: the whole cloud painted in one canvas (the same light model as `SphereView`, without
/// real glass), so turning, zooming and flying keep the display's frame rate. Labels and badges are
/// canvas symbols, rendered once and reused every frame.
struct SphereCanvasLayer: View {
    let frame: SphereFrame

    private static let lockSymbol = -2
    private static let checkSymbol = -3

    var body: some View {
        let entries = frame.entries
        Canvas { context, _ in
            for entry in entries {
                var layer = context
                layer.opacity = entry.fade
                let look = entry.look
                let center = entry.disc.center
                SpherePainter.underlay(look, at: center, in: &layer)
                SpherePainter.sphere(look, at: center, overGlass: false, in: &layer)
                let r = look.radius
                if r >= 11, look.isProtected || look.isSelected,
                   let badge = layer.resolveSymbol(id: look.isProtected ? Self.lockSymbol : Self.checkSymbol) {
                    let offset = SphereBadge.offset(r)
                    let scale = SphereBadge.size(r) / 22
                    var badgeLayer = layer
                    badgeLayer.translateBy(x: center.x + offset.width, y: center.y + offset.height)
                    badgeLayer.scaleBy(x: scale, y: scale)
                    badgeLayer.draw(badge, at: .zero)
                }
                if look.showsInnerLabel, let label = layer.resolveSymbol(id: Int(entry.disc.id)) {
                    layer.draw(label, at: CGPoint(x: center.x, y: center.y + r * 0.06))
                }
            }
        } symbols: {
            SphereBadge.lock(22).tag(Self.lockSymbol)
            SphereBadge.check(22).tag(Self.checkSymbol)
            ForEach(entries.filter { $0.look.nominal >= SphereLook.innerLabelRadius * 0.6 }, id: \.disc.id) { entry in
                SphereLabel(look: entry.look).tag(Int(entry.disc.id))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Read first: what the map shows, in words (the spheres follow, largest first).
struct SphereMapSummary: View {
    let model: SpaceLensModel
    let folder: SpaceNode
    let visible: [SpaceNode]

    var body: some View {
        let largest = visible.sorted { $0.size > $1.size }.prefix(3).map { "\($0.displayName) \(Format.bytes($0.size))" }
        Color.clear
            .accessibilityElement()
            .accessibilityLabel("Map of \(folder.id == SpaceTree.rootID ? (model.scannedTarget?.name ?? folder.name) : folder.name)")
            .accessibilityValue("\(Format.items(visible.count)), \(Format.bytes(folder.size)) in total. Largest: "
                                + ListFormatter.localizedString(byJoining: largest) + ".")
            .accessibilityHint("Spheres follow, largest first; their volume follows their size. Folders open, files can be selected.")
            .accessibilitySortPriority(1000)
    }
}

/// Too small, couldn't be read (with the Full Disk Access link when privacy blocked it), or not reached.
struct SphereMapEmptyState: View {
    let model: SpaceLensModel
    let tree: SpaceTree
    let folder: SpaceNode

    var body: some View {
        switch folder.status {
        case .complete:
            ModuleEmptyState(symbol: "circle.dashed", tint: LensColors.accent, title: "Too small to visualise",
                             message: folder.size == 0
                                 ? "There's nothing here that takes space. The list shows what the folder holds."
                                 : "Everything here adds up to \(Format.bytes(folder.size)), less than 1 MB. The list next to the map shows it all.")
        case .unreadable where folder.id == SpaceTree.rootID && tree.stats.rootError == EPERM && tree.stats.privacyDenied > 0:
            FullDiskAccessState(message: "macOS keeps \(name) private, so Space Lens couldn't read it. Allow Housekeeper under Full Disk Access, then scan again.")
        case .unreadable:
            ModuleEmptyState(symbol: "lock", tint: Palette.warning, title: "Couldn't read this folder",
                             message: unreadableMessage(folder.id == SpaceTree.rootID ? tree.stats.rootError : 0))
        case .notScanned:
            ModuleEmptyState(symbol: "pause.circle", tint: Palette.warning, title: "Not scanned",
                             message: "The scan was stopped before it reached this folder. Scan again to map it.")
        }
    }

    private var name: String { folder.id == SpaceTree.rootID ? (model.scannedTarget?.name ?? folder.name) : folder.name }

    private func unreadableMessage(_ code: Int32) -> String {
        switch code {
        case EACCES: "Its permissions don't let your account open it, so Space Lens can't measure it. Nothing was changed."
        case ENOENT: "It isn't there any more. Choose another folder."
        case EPERM: "macOS protects it, and Full Disk Access doesn't open it. Nothing was changed."
        default: "macOS didn't let Space Lens open it, so its size isn't known. Nothing was changed."
        }
    }
}

/// Name and size of the hovered sphere or list row, sliding in at the bottom of the map. A dark
/// capsule rather than glass: it floats over glass spheres.
struct SphereHoverCaption: View {
    let model: SpaceLensModel
    let tree: SpaceTree
    let stage: SphereStage
    let hidden: Bool
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if !hidden, let hovered = model.hovered, !tree.isGone(hovered), tree.parent(of: hovered) == model.current {
                caption(tree[hovered], protection: model.protection(of: hovered))
                    .id(hovered)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            } else if !hidden, stage.hoveringGroup {
                let cloud = model.cloud(of: model.current, aspect: stage.aspect)
                capsule {
                    Image(systemName: "square.stack.3d.up").foregroundStyle(Palette.secondary)
                    Text("\(cloud.groupedCount.formatted()) smaller items").fontWeight(.semibold)
                    Text(Format.bytes(cloud.groupedSize)).foregroundStyle(Palette.secondary).monospacedDigit()
                    Text("All of them are in the list.").foregroundStyle(Palette.tertiary)
                }
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .padding(Metrics.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true) // repeats the hovered sphere, which VoiceOver reads itself
        .animation(reduceMotion ? nil : Motion.snappy, value: model.hovered)
        .animation(reduceMotion ? nil : Motion.snappy, value: stage.hoveringGroup)
    }

    private func caption(_ node: SpaceNode, protection: SpaceLensPolicy.Protection?) -> some View {
        capsule {
            Image(systemName: protection == nil ? LensColors.symbol(for: node) : "lock.fill")
                .foregroundStyle(protection == nil ? LensColors.accent : Palette.secondary)
            Text(node.displayName).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
            Text(Format.bytes(node.size)).foregroundStyle(Palette.secondary).monospacedDigit()
            if let protection {
                Text(protection.explanation).foregroundStyle(Palette.tertiary).lineLimit(1).truncationMode(.tail)
            }
        }
    }

    private func capsule(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: Metrics.compact) { content() }
            .font(TypeScale.caption)
            .padding(.horizontal, Metrics.inner)
            .padding(.vertical, 7)
            .background(Capsule().fill(Palette.backgroundTop.opacity(0.9)))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
            .elevated(.rest) // M26 D1: the hint floats on the depth ramp's first step
    }
}

