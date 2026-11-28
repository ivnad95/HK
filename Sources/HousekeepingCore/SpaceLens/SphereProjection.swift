import CoreGraphics
import Foundation

/// An orbiting camera around a point of the sphere cloud. World axes: x right, y up, z towards
/// the viewer at rest. `yaw` turns the cloud about y, `pitch` tilts it (positive = seen from above).
public struct SphereCamera: Sendable, Equatable {
    public var yaw: Double
    public var pitch: Double
    /// From `target` to the eye, in world units (the cloud fits in the unit sphere).
    public var distance: Double
    public var target: SIMD3<Double>

    /// Far enough that perspective reads as depth without making near spheres look much bigger
    /// than they are (front ↔ back of the cloud: about 1.5×).
    public static let restingDistance = 5.2
    public static let pitchLimit = 1.05
    public static let zoomRange: ClosedRange<Double> = 0.7...2.4
    /// Head-on: the spiral faces the viewer (see `SphereLayout`), so nothing covers anything.
    public static let resting = SphereCamera(yaw: 0, pitch: 0, distance: restingDistance, target: .zero)

    public init(yaw: Double, pitch: Double, distance: Double, target: SIMD3<Double> = .zero) {
        self.yaw = yaw
        self.pitch = pitch
        self.distance = distance
        self.target = target
    }

    /// 1 at rest; larger is closer.
    public var zoom: Double { Self.restingDistance / distance }

    /// Turns the view; pitch stays within ±`pitchLimit`.
    public mutating func orbit(yaw deltaYaw: Double, pitch deltaPitch: Double) {
        yaw += deltaYaw
        pitch = min(Self.pitchLimit, max(-Self.pitchLimit, pitch + deltaPitch))
    }

    /// Moves closer or further; zoom stays within `zoomRange`.
    public mutating func setZoom(_ zoom: Double) {
        distance = Self.restingDistance / min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, zoom))
    }

    /// World → camera space: x right, y up, z towards the eye (the eye sits at z = `distance`).
    public func view(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let q = point - target
        let (sinYaw, cosYaw) = (sin(yaw), cos(yaw))
        let x = cosYaw * q.x + sinYaw * q.z
        let z1 = -sinYaw * q.x + cosYaw * q.z
        let (sinPitch, cosPitch) = (sin(pitch), cos(pitch))
        return SIMD3(x, cosPitch * q.y - sinPitch * z1, sinPitch * q.y + cosPitch * z1)
    }
}

/// A sphere as drawn: a disc on screen, plus how far it is from the eye.
public struct ProjectedSphere: Sendable, Equatable {
    public let id: Int32
    /// Index into the layout the projection was made from.
    public let index: Int
    public let center: CGPoint
    public let radius: CGFloat
    /// Distance from the eye along the view axis: larger is further away.
    public let depth: Double

    public func contains(_ point: CGPoint) -> Bool {
        let dx = point.x - center.x, dy = point.y - center.y
        return dx * dx + dy * dy <= radius * radius
    }
}

/// Perspective projection of a sphere cloud into a rectangle of the view.
public struct SphereProjector: Sendable, Equatable {
    /// Where the cloud is drawn.
    public let frame: CGRect
    /// The screen point of the camera target (the middle of `frame` unless fitted otherwise).
    public let origin: CGPoint
    /// Screen points per world unit at depth 1.
    public let focal: Double

    /// Spheres closer than this in front of the eye (or around it) aren't drawn.
    public static let nearPlane = 0.05

    public init(frame: CGRect, focal: Double, origin: CGPoint? = nil) {
        self.frame = frame
        self.focal = focal
        self.origin = origin ?? CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Fills `frame` with the cloud as the resting camera sees it, centred on what it covers (so a
    /// lopsided spiral still sits in the middle). With `orbitBounds`, the focal length is also small
    /// enough that turning the cloud all the way round (every 5° of yaw) keeps it inside them.
    public static func fitting(_ spheres: [SphereLayout.Sphere], in frame: CGRect, orbitBounds: CGRect? = nil) -> SphereProjector {
        guard let rest = outline(spheres, camera: .resting) else { return SphereProjector(frame: frame, focal: 0) }
        let span = rest.high - rest.low
        var focal = min(Double(frame.width) / max(span.x, 1e-12), Double(frame.height) / max(span.y, 1e-12))
        let middle = (rest.low + rest.high) / 2
        let centre = SIMD2(Double(frame.midX), Double(frame.midY))
        if let bounds = orbitBounds {
            var low = rest.low, high = rest.high
            var camera = SphereCamera.resting
            for step in 1..<72 {
                camera.yaw = Double(step) * .pi / 36
                guard let turned = outline(spheres, camera: camera) else { continue }
                low = pointwiseMin(low, turned.low)
                high = pointwiseMax(high, turned.high)
            }
            // A point p (at focal 1) lands at centre + (p − middle) · focal: each side gives a limit.
            let room = [centre.x - Double(bounds.minX), Double(bounds.maxX) - centre.x,
                        centre.y - Double(bounds.minY), Double(bounds.maxY) - centre.y]
            let need = [middle.x - low.x, high.x - middle.x, middle.y - low.y, high.y - middle.y]
            for (room, need) in zip(room, need) where need > 1e-12 { focal = min(focal, max(0, room) / need) }
        }
        focal = max(0, focal)
        return SphereProjector(frame: frame, focal: focal,
                               origin: CGPoint(x: centre.x - middle.x * focal, y: centre.y - middle.y * focal))
    }

    /// The bounding box of the cloud on screen at focal length 1, around the camera target (x right,
    /// y down), or nil when no sphere is in front of the eye.
    static func outline(_ spheres: [SphereLayout.Sphere], camera: SphereCamera) -> (low: SIMD2<Double>, high: SIMD2<Double>)? {
        var box: (low: SIMD2<Double>, high: SIMD2<Double>)?
        for sphere in spheres {
            let v = camera.view(sphere.center)
            let depth = camera.distance - v.z
            guard depth > sphere.radius + nearPlane else { continue }
            let center = SIMD2(v.x, -v.y) / depth
            let reach = sphere.radius / depth
            box = (pointwiseMin(box?.low ?? center, center - reach), pointwiseMax(box?.high ?? center, center + reach))
        }
        return box
    }

    /// Screen discs in painter's order: furthest first, nearest last (ties by layout order).
    /// Spheres behind the eye, or with the eye inside them, are left out.
    public func project(_ spheres: [SphereLayout.Sphere], camera: SphereCamera) -> [ProjectedSphere] {
        var projected: [ProjectedSphere] = []
        projected.reserveCapacity(spheres.count)
        for (index, sphere) in spheres.enumerated() {
            let v = camera.view(sphere.center)
            let depth = camera.distance - v.z
            guard depth > sphere.radius + Self.nearPlane else { continue }
            let scale = focal / depth
            projected.append(ProjectedSphere(
                id: sphere.id, index: index,
                center: CGPoint(x: Double(origin.x) + v.x * scale, y: Double(origin.y) - v.y * scale),
                radius: CGFloat(sphere.radius * scale), depth: depth))
        }
        projected.sort { $0.depth != $1.depth ? $0.depth > $1.depth : $0.index < $1.index }
        return projected
    }

    /// Whether a nearer sphere covers any of the ten points where a two-line label sits across `disc` (x at
    /// ±0.72, ±0.36 and 0 of the radius; y at −0.16 and +0.28). Spheres under `minimumRadius` carry no label.
    /// M26 P16: no per-call allocation, and a sphere whose disc stays clear of the label's box is skipped
    /// before any point is tried (same answer as testing every point: a point it contains is within its
    /// radius of the box).
    public static func labelCovered(_ disc: ProjectedSphere, by nearer: ArraySlice<ProjectedSphere>,
                                    minimumRadius: CGFloat) -> Bool {
        guard disc.radius >= minimumRadius else { return false }
        let r = disc.radius
        let minX = disc.center.x - 0.72 * r, maxX = disc.center.x + 0.72 * r
        let minY = disc.center.y - 0.16 * r, maxY = disc.center.y + 0.28 * r
        for front in nearer {
            let dx = max(minX - front.center.x, 0, front.center.x - maxX)
            let dy = max(minY - front.center.y, 0, front.center.y - maxY)
            guard dx * dx + dy * dy <= front.radius * front.radius else { continue }
            for x in Self.labelColumns {
                let px = disc.center.x + r * x
                if front.contains(CGPoint(x: px, y: minY)) || front.contains(CGPoint(x: px, y: maxY)) { return true }
            }
        }
        return false
    }

    private static let labelColumns: [CGFloat] = [-0.72, -0.36, 0, 0.36, 0.72]

    /// The front-most sphere under `point`, given spheres in painter's order.
    public static func hitTest(_ point: CGPoint, in painterOrder: [ProjectedSphere]) -> ProjectedSphere? {
        painterOrder.last { $0.contains(point) }
    }
}
