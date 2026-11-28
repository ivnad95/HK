import Foundation

/// Space Lens' 3D map: which children of a folder become spheres and where they sit in space.
/// Pure geometry, no UI. Projection and hit-testing are in `SphereProjection.swift`.
///
/// - A sphere's volume follows its bytes (radius ∝ ∛size), with a floor so specks stay visible.
/// - Ordered, not scattered: the largest sits in the middle, and the others follow in descending
///   size along a golden-angle (phyllotaxis) spiral, clockwise from 12 o'clock, each as close to the
///   middle as it fits. The "N smaller items" sphere comes last, on the outside.
/// - The spiral is packed as the resting camera sees it (`SphereCamera.resting`, head-on): there,
///   no sphere covers another, and neighbours keep an even gap.
/// - It lies on a gentle dome (the further from the middle, the further back), so turning the
///   cloud shows its depth.
/// - The cloud fits in the unit sphere, whichever way it turns; the projector scales it to the view.
public enum SphereLayout {
    /// Spheres shown for one folder; the rest share one "N smaller items" sphere.
    public static let cap = 40
    /// Children below this share of the largest one also join the "smaller items" sphere (they'd be specks).
    /// M23: 1 % (was 0.3 %), so a home folder shows a few dozen spheres that mean something, not a ring of beads.
    public static let minimumShare = 0.01
    /// ID of the "N smaller items" sphere.
    public static let groupID: Int32 = -1
    /// Smallest radius, relative to the largest sphere.
    public static let minimumRadius = 0.12
    /// Space between neighbours as the resting camera sees them, as a share of the middle sphere's radius.
    public static let gap = 0.07
    /// How far back the dome falls one unit out from the middle (world units; the cloud spans about two).
    public static let domeDepth = 0.45
    /// Turn between one sphere of the spiral and the next, clockwise (≈ 137.5°).
    public static let goldenAngle = Double.pi * (3 - 5.0.squareRoot())

    public struct Item: Sendable, Equatable {
        public let id: Int32
        public let size: Int64

        public init(id: Int32, size: Int64) {
            self.id = id
            self.size = size
        }
    }

    /// The items to draw, largest first, then the "smaller items" group (if any) with `groupID` and
    /// the total size of what it holds.
    public struct Picked: Sendable, Equatable {
        public var items: [Item]
        public var groupedCount: Int
        public var groupedSize: Int64
    }

    public struct Sphere: Sendable, Equatable {
        public let id: Int32
        public let size: Int64
        public var center: SIMD3<Double>
        public var radius: Double
    }

    /// The `cap` largest children holding at least `minimumShare` of the largest one's size; the rest
    /// are grouped. A "group" of one is shown as itself. Empty children are left out.
    public static func pick(_ children: [Item], cap: Int = cap, minimumShare: Double = minimumShare) -> Picked {
        let sorted = children.filter { $0.size > 0 }.sorted(by: largestFirst)
        guard let largest = sorted.first else { return Picked(items: [], groupedCount: 0, groupedSize: 0) }
        let floor = Double(largest.size) * minimumShare
        // Sorted, so everything grouped is smaller than everything shown.
        let shownCount = min(cap, sorted.prefix { Double($0.size) >= floor }.count)
        let shown = Array(sorted[..<shownCount])
        let rest = sorted[shownCount...]
        if rest.count <= 1 { return Picked(items: sorted, groupedCount: 0, groupedSize: 0) }
        let restSize = rest.reduce(Int64(0)) { $0 + $1.size }
        return Picked(items: shown + [Item(id: groupID, size: restSize)], groupedCount: rest.count, groupedSize: restSize)
    }

    /// Positions and radii for `items` (any order; the same set always gives the same result), in
    /// spiral order: the largest first, the group last. `aspect` is the view's width / height: the
    /// spiral stretches a little to fill wide or tall views.
    public static func layout(_ items: [Item], aspect: Double = 1) -> [Sphere] {
        let ordered = spiralOrder(items)
        guard !ordered.isEmpty else { return [] }
        let relative = relativeRadii(ordered)
        let stretchFactor = stretch(for: aspect)
        // Perspective and the dome don't scale linearly, so the scale that makes the cloud just fit
        // the unit sphere takes a few rounds; the largest packing that fits wins.
        let target = 1 - 1e-4
        var scale = (0.45 / (stretchFactor * relative.reduce(0) { $0 + $1 * $1 })).squareRoot()
        var best: Packing?
        for _ in 0..<24 {
            let packing = pack(relative, scale: scale, stretch: stretchFactor)
            if packing.reach <= 1, packing.reach > (best?.reach ?? 0) { best = packing }
            if packing.reach <= 1, packing.reach > target - 1e-7 { break }
            scale *= target / packing.reach
        }
        if best == nil || best!.reach < 0.97 {
            coreLog.notice("sphere layout: scale didn't settle (\(best?.reach ?? 0, privacy: .public)); shrinking until it fits")
            for _ in 0..<200 {
                scale *= 0.995
                let packing = pack(relative, scale: scale, stretch: stretchFactor)
                if packing.reach <= 1 { best = packing; break }
            }
        }
        guard let packing = best else { return [] }
        return ordered.indices.map { index in
            Sphere(id: ordered[index].id, size: ordered[index].size, center: packing.centers[index], radius: packing.radii[index])
        }
    }

    /// Largest first; ties by ID, so the order never depends on the input order.
    static func largestFirst(_ a: Item, _ b: Item) -> Bool { a.size != b.size ? a.size > b.size : a.id < b.id }

    /// Non-empty items, largest first, with the "smaller items" group last whatever its size.
    static func spiralOrder(_ items: [Item]) -> [Item] {
        let present = items.filter { $0.size > 0 }
        return present.filter { $0.id != groupID }.sorted(by: largestFirst) + present.filter { $0.id == groupID }
    }

    /// Radii relative to the largest named sphere: volume follows size, above a floor. The group is
    /// never drawn larger than that sphere, so the middle stays the largest.
    static func relativeRadii(_ ordered: [Item]) -> [Double] {
        let largest = Double((ordered.first { $0.id != groupID } ?? ordered[0]).size)
        return ordered.map { item in
            let radius = max(minimumRadius, cbrt(Double(item.size) / largest))
            return item.id == groupID ? min(1, radius) : radius
        }
    }

    /// Horizontal stretch of the spiral for a view of `aspect` (width / height).
    static func stretch(for aspect: Double) -> Double { min(1.7, max(0.75, aspect.isFinite ? aspect : 1)) }

    /// Where sphere `k` (1…) of the spiral heads from the middle, before stretching: clockwise from
    /// 12 o'clock (x right, y up).
    static func heading(_ k: Int) -> Double { Double(k - 1) * goldenAngle }

    // MARK: Packing

    struct Packing {
        var centers: [SIMD3<Double>]
        var radii: [Double]
        /// How far the cloud reaches from the origin.
        var reach: Double
    }

    /// Depth of the dome's middle, so the cloud's depth is roughly centred on the orbit's pivot.
    private static let domeTop = domeDepth * 0.4

    /// Packs the spiral as the resting camera sees it, in "screen" units: world units at the camera
    /// target's depth. Sphere `k` heads out along its spiral direction, as close to the middle as it
    /// fits (and never closer than the one before), then sits back on the dome along its line of sight,
    /// so it's seen exactly where it was packed, only slightly smaller.
    static func pack(_ relative: [Double], scale: Double, stretch: Double) -> Packing {
        let radii = relative.map { $0 * scale }
        var screen = [SIMD2<Double>](repeating: .zero, count: radii.count)
        var discs = [Double](repeating: 0, count: radii.count)
        var centers = [SIMD3<Double>](repeating: .zero, count: radii.count)
        let middle = lift(.zero)
        discs[0] = radii[0] * middle.factor
        centers[0] = SIMD3(0, 0, middle.z)
        let space = gap * discs[0]
        var edge = 0.0
        for k in radii.indices.dropFirst() {
            let angle = heading(k)
            let direction = SIMD2(stretch * sin(angle), cos(angle))
            let along = (direction * direction).sum().squareRoot()
            // Never nearer the middle than the spheres before, give or take its own width (near edges,
            // in spiral units), so it can still take a slot left in the ring they're on.
            let size = radii[k] * lift(direction * edge).factor / along
            let start = max(0, edge - 2 * size) + size
            let t = firstFree(from: start, along: direction, radius: radii[k], placed: screen[..<k], discs: discs[..<k], space: space)
            let point = direction * t
            let lifted = lift(point)
            screen[k] = point
            discs[k] = radii[k] * lifted.factor
            centers[k] = SIMD3(point.x / lifted.factor, point.y / lifted.factor, lifted.z)
            edge = max(edge, t - discs[k] / along)
        }
        let reach = zip(centers, radii).map { $0.length + $1 }.max() ?? 1
        return Packing(centers: centers, radii: radii, reach: reach)
    }

    /// The dome under a screen point: its depth, and how much smaller things there look than at the
    /// camera target's depth (the resting camera looks straight down the z axis).
    private static func lift(_ point: SIMD2<Double>) -> (z: Double, factor: Double) {
        let eye = SphereCamera.restingDistance
        let z = domeTop - domeDepth * (point * point).sum()
        return (z, eye / (eye - z))
    }

    /// The smallest t ≥ `start` where a sphere of `radius` at `direction * t` keeps `space` from every
    /// placed disc. Each disc blocks one stretch of the ray; once past it, it never blocks again (a
    /// disc further out only gets smaller), so this takes at most one jump per disc.
    private static func firstFree(from start: Double, along direction: SIMD2<Double>, radius: Double,
                                  placed: ArraySlice<SIMD2<Double>>, discs: ArraySlice<Double>, space: Double) -> Double {
        let disc = { (t: Double) in radius * lift(direction * t).factor }
        var t = start
        for _ in 0...(2 * placed.count + 1) {
            guard let exit = exit(at: t, size: disc(t), direction, placed, discs, space) else { return t }
            // Further out the new disc is a little smaller: try the exit worked out with that size.
            let size = disc(exit)
            if let closer = Self.exit(at: t, size: size, direction, placed, discs, space), closer < exit,
               Self.exit(at: closer, size: disc(closer), direction, placed, discs, space) == nil {
                return closer
            }
            t = exit
        }
        coreLog.notice("sphere layout: no free spot found along the spiral; placing at \(t, privacy: .public)")
        return t
    }

    /// Past every disc a disc of `size` at `direction * t` overlaps: the furthest point along the ray
    /// where it no longer does, or nil when it's free.
    private static func exit(at t: Double, size: Double, _ direction: SIMD2<Double>, _ placed: ArraySlice<SIMD2<Double>>,
                             _ discs: ArraySlice<Double>, _ space: Double) -> Double? {
        let point = direction * t
        let along = (direction * direction).sum()
        var furthest: Double?
        for j in placed.indices {
            let reach = size + discs[j] + space
            let offset = point - placed[j]
            guard (offset * offset).sum() < reach * reach * (1 - 1e-12) else { continue }
            // |s·direction − placed|² = reach², the larger root.
            let projection = (direction * placed[j]).sum()
            let c = (placed[j] * placed[j]).sum() - reach * reach
            let root = (projection + max(0, projection * projection - along * c).squareRoot()) / along
            furthest = max(furthest ?? t, root * (1 + 1e-12) + 1e-12)
        }
        return furthest
    }
}

extension SIMD3 where Scalar == Double {
    var length: Double { (self * self).sum().squareRoot() }
}
