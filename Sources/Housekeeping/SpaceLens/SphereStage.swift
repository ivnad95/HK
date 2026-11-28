import AppKit
import HousekeepingCore
import SwiftUI

/// The sphere map's camera and motion: drag to orbit (with inertia), zoom, and the flights between
/// folders. Motion is a function of time while it runs (`frame(at:)`, drawn by a paused-when-idle
/// `TimelineView`), so nothing ticks while the map is still.
@MainActor @Observable
final class SphereStage {
    /// What the map shows at one moment: the current folder's cloud and, during a flight, the one
    /// it's leaving.
    struct Frame {
        var camera: SphereCamera
        /// 0 = gathered into a point, 1 = laid out (the cloud blooms from 0 to 1).
        var bloom = 1.0
        var opacity = 1.0
        /// Spheres the camera passes close to fade out, so a flight never fills the view with them.
        var nearFade = false
        var outgoing: Outgoing?
    }

    struct Outgoing {
        let folder: Int32
        var camera: SphereCamera
        var bloom: Double
        var opacity: Double
        /// The sphere being flown into: it may fill the view (no near fade).
        var focus: Int32?
        /// A cloud shrinking away keeps no labels (they'd sit on top of the new cloud's).
        var labels = true
    }

    enum Kind {
        case inertia(from: SphereCamera, velocity: SIMD2<Double>)
        case glide(from: SphereCamera, to: SphereCamera)
        /// Selection focus: the camera leans in on a sphere (ease-out zoom, the centring overshoots a
        /// touch and settles). Not a flight: hover and clicks stay live.
        case lean(from: SphereCamera, to: SphereCamera)
        /// First appearance: the cloud blooms out of the centre.
        case bloom
        /// The camera flies into `via` (a sphere of `previous`), and the new cloud blooms out of it.
        case into(previous: Int32, from: SphereCamera, via: SphereLayout.Sphere)
        /// Back up: the camera starts inside `via` (a sphere of the new cloud) and pulls out, while the
        /// folder we left shrinks back into it.
        case outOf(previous: Int32, from: SphereCamera, via: SphereLayout.Sphere)
        /// Unrelated folders: cross-fade.
        case across(previous: Int32, from: SphereCamera)
    }

    struct Motion {
        let start: Date
        let duration: Double
        let kind: Kind
    }

    /// Where the camera rests (orbit and zoom).
    private(set) var camera = SphereCamera.resting
    private(set) var motion: Motion?
    private(set) var isDragging = false
    /// The pointer is over the "N smaller items" sphere (it isn't a node, so it isn't `model.hovered`).
    var hoveringGroup = false
    /// Benchmark only (`spaceLens:orbit`): keep real glass while the map moves.
    var keepsGlassWhileMoving = false
    /// The pointer is over the stage (scroll-wheel zoom applies).
    @ObservationIgnored var pointerInside = false
    /// The stage's current width / height, to rebuild the previous folder's cloud for a flight.
    @ObservationIgnored var aspect = 1.6

    /// When the map last came to rest: the moving map's canvas fades out over the still spheres.
    private(set) var restedAt: Date?

    @ObservationIgnored private var dragOrigin: SphereCamera?
    @ObservationIgnored private var zoomOrigin: Double?
    @ObservationIgnored private var finish: Task<Void, Never>?
    @ObservationIgnored private var restEnd: Task<Void, Never>?

    /// Radians of orbit per point dragged.
    static let dragRate = 0.0085
    /// Inertia time constant: the spin decays to 1/e in this many seconds.
    static let inertiaDecay = 0.32
#if HOUSEKEEPER_DEV
    /// `HK_LENS_MOTION_SCALE` slows flights and blooms down for frame-by-frame screenshots (development builds).
    static let timeScale = max(1, Double(ProcessInfo.processInfo.environment["HK_LENS_MOTION_SCALE"] ?? "") ?? 1)
#else
    static let timeScale = 1.0
#endif

    /// How long the moving map's canvas takes to fade out over the still spheres once the map rests.
    static let restFade = 0.22

    /// The timeline ticks while something moves, and while the canvas fades out after it.
    var isAnimating: Bool { motion != nil || restedAt != nil }
    var isMoving: Bool { isDragging || motion != nil }
    /// The moving map's canvas: fully shown while the map moves, then fading out over the still
    /// spheres (which are already in place underneath). Computed from time, and the canvas leaves once
    /// `restedAt` clears, rather than with an opacity transition inside the pausing timeline: that one
    /// could stop part-way (seen with the window occluded) and leave a painted copy over the glass.
    func canvasOpacity(at date: Date) -> Double {
        if isMoving { return 1 }
        guard let restedAt else { return 0 }
        return max(0, 1 - date.timeIntervalSince(restedAt) / Self.restFade)
    }

    var isFlying: Bool {
        guard let motion else { return false }
        switch motion.kind {
        case .inertia, .glide, .lean: return false
        default: return true
        }
    }

    // MARK: Orbit and zoom

    /// The user took the camera (drag, zoom, pinch, zoom buttons, Reset View): ends any motion and
    /// forgets the pre-focus camera, so a later `unfocus` eases out from where they left the view
    /// instead of yanking it back to a stale one. Only user input calls this; a lean finishing on
    /// its own goes through `settle()` and keeps `beforeFocus`.
    private func interrupt() {
        settle()
        beforeFocus = nil
    }

    func drag(by translation: CGSize) {
        if dragOrigin == nil {
            interrupt()
            dragOrigin = camera
            isDragging = true
        }
        guard var next = dragOrigin else { return }
        next.orbit(yaw: Double(translation.width) * Self.dragRate, pitch: Double(translation.height) * Self.dragRate)
        camera = next
    }

    /// Lets go: the cloud keeps turning and slows down (not with reduced motion).
    func endDrag(velocity: CGSize, reduceMotion: Bool) {
        dragOrigin = nil
        isDragging = false
        let spin = SIMD2(Double(velocity.width), Double(velocity.height)) * Self.dragRate
        let speed = max(abs(spin.x), abs(spin.y))
        guard !reduceMotion, speed > 0.4 else { rest(); return }
        // Runs until the spin drops below 0.05 rad/s.
        let duration = min(3, Self.inertiaDecay * log(speed / 0.05))
        start(.inertia(from: camera, velocity: spin), duration: duration)
    }

    func zoom(by factor: Double) {
        guard !isFlying else { return }
        interrupt()
        camera.setZoom(camera.zoom * factor)
    }

    func magnify(_ magnification: Double) {
        guard !isFlying else { return }
        if zoomOrigin == nil {
            interrupt()
            zoomOrigin = camera.zoom
        }
        camera.setZoom((zoomOrigin ?? 1) * magnification)
    }

    func endMagnify() { zoomOrigin = nil }

    /// Zoom buttons and Reset View glide there (or jump, with reduced motion).
    func glide(zoomBy factor: Double? = nil, reset: Bool = false, reduceMotion: Bool) {
        guard !isFlying else { return }
        interrupt()
        var target = camera
        if reset { target = .resting } else if let factor { target.setZoom(camera.zoom * factor) }
        move(to: target, lean: false, duration: 0.6, reduceMotion: reduceMotion)
    }

    // MARK: Selection focus (M23)

    /// The camera before the first focus of this folder: where `unfocus` goes back to. Cleared by
    /// `interrupt()` (the user took over) and `folderChanged`.
    @ObservationIgnored private var beforeFocus: SphereCamera?

    /// Leans the camera in on a sphere the user just selected: centres it and zooms a little.
    /// Focusing what is already centred and zoomed (second click, the list re-selecting) is a no-op.
    func focus(on sphere: SphereLayout.Sphere, reduceMotion: Bool) {
        guard !isFlying else { return }
        settle()
        if beforeFocus == nil { beforeFocus = camera }
        var target = camera
        target.target = sphere.center
        target.setZoom(min(SphereCamera.zoomRange.upperBound, max(camera.zoom, 1) * 1.25))
        move(to: target, lean: true, duration: 0.6, reduceMotion: reduceMotion)
    }

    /// Nothing selected any more: back to the view before the first focus (same orbit, whole cloud).
    func unfocus(reduceMotion: Bool) {
        guard let back = beforeFocus else { return }
        beforeFocus = nil
        guard !isFlying else { return }
        settle()
        var target = camera
        target.target = .zero
        target.setZoom(back.zoom)
        move(to: target, lean: false, duration: 0.5, reduceMotion: reduceMotion)
    }

    /// Eases the camera to `target` (a lean for focus, a glide otherwise), or jumps with reduced
    /// motion. Nothing happens when the camera is already there, within float drift.
    private func move(to target: SphereCamera, lean: Bool, duration: Double, reduceMotion: Bool) {
        guard !Self.nearlyEqual(target, camera) else { return }
        if !reduceMotion {
            start(lean ? .lean(from: camera, to: target) : .glide(from: camera, to: target), duration: duration)
        }
        camera = target
    }

    private static func nearlyEqual(_ a: SphereCamera, _ b: SphereCamera, tolerance: Double = 1e-6) -> Bool {
        let d = a.target - b.target
        return abs(a.yaw - b.yaw) < tolerance && abs(a.pitch - b.pitch) < tolerance
            && abs(a.distance - b.distance) < tolerance
            && abs(d.x) < tolerance && abs(d.y) < tolerance && abs(d.z) < tolerance
    }

    // MARK: Folder changes

    func appear(reduceMotion: Bool) {
        guard !reduceMotion else { return }
        start(.bloom, duration: 0.9)
    }

    /// The map moved from `previous` to `current`: fly in, fly out, or cross-fade.
    func folderChanged(from previous: Int32, to current: Int32, tree: SpaceTree,
                       cloudOf: (Int32) -> SphereCloud, reduceMotion: Bool) {
        if reduceMotion {
            suspend()
        } else {
            settle()
        }
        beforeFocus = nil
        let from = camera
        camera = .resting // every folder opens on its ordered, head-on view
        guard !reduceMotion, previous != current, Int(previous) < tree.nodeCount else { return }
        if tree.isAncestor(previous, of: current), let via = Self.step(from: previous, towards: current, tree: tree, cloud: cloudOf(previous)) {
            start(.into(previous: previous, from: from, via: via), duration: 1.05)
        } else if tree.isAncestor(current, of: previous), let via = Self.step(from: current, towards: previous, tree: tree, cloud: cloudOf(current)) {
            start(.outOf(previous: previous, from: from, via: via), duration: 0.95)
        } else {
            start(.across(previous: previous, from: from), duration: 0.6)
        }
    }

    /// In `outer`'s cloud, the sphere on the way down to `inner` (or the group holding it).
    private static func step(from outer: Int32, towards inner: Int32, tree: SpaceTree, cloud: SphereCloud) -> SphereLayout.Sphere? {
        let chain = tree.ancestry(of: inner)
        guard let index = chain.firstIndex(of: outer), index + 1 < chain.count else { return nil }
        return cloud.sphereOrGroup(chain[index + 1])
    }

    // MARK: Frames

    func frame(at date: Date) -> Frame {
        guard let motion else { return Frame(camera: camera) }
        let t = min(1, max(0, date.timeIntervalSince(motion.start) / motion.duration))
        let resting = camera
        switch motion.kind {
        case .inertia(let from, let velocity):
            let travel = Self.inertiaDecay * (1 - exp(-t * motion.duration / Self.inertiaDecay))
            var spun = from
            spun.orbit(yaw: velocity.x * travel, pitch: velocity.y * travel)
            return Frame(camera: spun)
        case .glide(let from, let to):
            return Frame(camera: Self.mix(from, to, Ease.inOut(t)))
        case .lean(let from, let to):
            // Zoom eases out; the centring overshoots the sphere by ~4% and settles back onto it.
            var leaning = Self.mix(from, to, Ease.out(t))
            leaning.target = from.target + (to.target - from.target) * Ease.outBack(t, overshoot: 1.0)
            return Frame(camera: leaning)
        case .bloom:
            // `bloom` is linear: each sphere's stagger and spring are `SphereFrame.bloomed`'s.
            return Frame(camera: resting, bloom: t, opacity: Ease.clamp(t / 0.35))
        case .into(let previous, let from, let via):
            // Turn to the sphere, dive slowly at first and arrive fast just outside its glass. The near
            // fade takes its siblings on the way; the sphere itself stays until the children have
            // bloomed out of its centre (largest first, staggered).
            var diving = from
            diving.target = from.target + (via.center - from.target) * Ease.inOut(Ease.clamp(t / 0.5))
            diving.distance = Self.mixDistance(from.distance, max(via.radius * 1.08, 0.06), Ease.dive(Ease.clamp((t - 0.1) / 0.6)))
            return Frame(camera: resting, bloom: Ease.clamp((t - 0.4) / 0.6), opacity: Ease.clamp((t - 0.4) / 0.3),
                         outgoing: Outgoing(folder: previous, camera: diving, bloom: 1,
                                            opacity: 1 - Ease.clamp((t - 0.5) / 0.25), focus: via.id))
        case .outOf(let previous, let from, let via):
            // The children gather back into the parent sphere (smallest first) as the camera starts
            // pulling out of it, then it re-centres on the whole cloud.
            var pulling = resting
            pulling.target = via.center + (resting.target - via.center) * Ease.inOut(Ease.clamp((t - 0.3) / 0.7))
            pulling.distance = Self.mixDistance(max(via.radius * 1.08, 0.06), resting.distance, Ease.out(Ease.clamp((t - 0.15) / 0.7)))
            return Frame(camera: pulling, opacity: Ease.clamp((t - 0.05) / 0.4), nearFade: true,
                         outgoing: Outgoing(folder: previous, camera: from, bloom: max(0.02, 1 - Ease.clamp(t / 0.55)),
                                            opacity: 1 - Ease.clamp((t - 0.3) / 0.3), labels: false))
        case .across(let previous, let from):
            return Frame(camera: resting, bloom: 0.9 + 0.1 * Ease.out(Ease.clamp((t - 0.15) / 0.85)),
                         opacity: Ease.clamp((t - 0.15) / 0.5),
                         outgoing: Outgoing(folder: previous, camera: from, bloom: 1, opacity: 1 - Ease.clamp(t / 0.45)))
        }
    }

    // MARK: Running motion

    /// `timeScale` stretches everything but inertia (glides, leans, blooms, flights).
    private func start(_ kind: Kind, duration: Double) {
        let duration: Double = switch kind {
        case .inertia: duration
        default: duration * Self.timeScale
        }
        finish?.cancel()
        restEnd?.cancel()
        restEnd = nil
        restedAt = nil
        let motion = Motion(start: Date(), duration: duration, kind: kind)
        self.motion = motion
        finish = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self, self.motion?.start == motion.start else { return }
            self.settle()
        }
    }

    /// Ends any running motion where it is now (inertia keeps the angle it reached).
    func settle() {
        guard let motion else { return }
        finish?.cancel()
        finish = nil
        if case .inertia = motion.kind { camera = frame(at: Date()).camera }
        self.motion = nil
        if !isDragging { rest() }
    }

    /// Suspends all stage motion, drags, and pending fade timers (called when the map disappears or under Reduce Motion).
    func suspend() {
        finish?.cancel()
        finish = nil
        restEnd?.cancel()
        restEnd = nil
        dragOrigin = nil
        zoomOrigin = nil
        isDragging = false
        if case .inertia = motion?.kind {
            camera = frame(at: Date()).camera
        }
        motion = nil
        restedAt = nil
    }

    /// The map came to rest: the canvas fades out over the still spheres, then the timeline pauses.
    /// Not while the window is off screen (another Space, the screen locked): macOS doesn't redraw an
    /// occluded window, so the fade would freeze part-way and leave the canvas over the glass.
    private func rest() {
        guard NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain && $0.occlusionState.contains(.visible) }) else {
            restEnd?.cancel()
            restedAt = nil
            return
        }
        restedAt = Date()
        restEnd?.cancel()
        restEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.restFade + 0.05))
            guard !Task.isCancelled, let self else { return }
            self.restedAt = nil
        }
    }

    /// Orbit angles interpolate along the shorter way round; distance interpolates geometrically,
    /// so zooming feels even.
    private static func mix(_ a: SphereCamera, _ b: SphereCamera, _ t: Double) -> SphereCamera {
        var yawDelta = (b.yaw - a.yaw).truncatingRemainder(dividingBy: 2 * .pi)
        if yawDelta > .pi { yawDelta -= 2 * .pi } else if yawDelta < -.pi { yawDelta += 2 * .pi }
        return SphereCamera(yaw: a.yaw + yawDelta * t, pitch: a.pitch + (b.pitch - a.pitch) * t,
                            distance: mixDistance(a.distance, b.distance, t),
                            target: a.target + (b.target - a.target) * t)
    }

    private static func mixDistance(_ a: Double, _ b: Double, _ t: Double) -> Double { a * pow(b / a, t) }
}

/// Easing curves for the map's motion (t in 0…1).
enum Ease {
    static func clamp(_ t: Double) -> Double { min(1, max(0, t)) }
    static func `in`(_ t: Double) -> Double { t * t * t }
    static func out(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
    static func inOut(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
    /// A dive: cubic ease-in over the first 60%, then a quicker quadratic ease-out (same slope at the join).
    static func dive(_ t: Double) -> Double { t < 0.6 ? 0.5 * pow(t / 0.6, 3) : 1 - 0.5 * pow((1 - t) / 0.4, 2) }
    /// Ease-out with a small overshoot, settling like a spring. Peak overshoot is 4·c1³ / (27·(c1+1)²):
    /// about 5% at the default 1.2 (the bloom), 4% at 1.0 (the lean), 10% at the CSS-standard 1.70158.
    static func outBack(_ t: Double, overshoot c1: Double = 1.2) -> Double {
        let c3 = c1 + 1
        return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    }
}
