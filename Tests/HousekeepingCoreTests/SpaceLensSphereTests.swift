import CoreGraphics
import Foundation
import Testing
@testable import HousekeepingCore

/// The 3D sphere map's geometry: picking, packing, projection and hit-testing.
@Suite("SpaceLens spheres")
struct SpaceLensSphereTests {
    typealias Item = SphereLayout.Item

    /// Size distributions the map meets: a home folder, equal siblings, one giant, a single item, two
    /// items, a full 49, and a seeded random spread over six orders of magnitude.
    static let distributions: [(String, [Item])] = {
        var random = SeededGenerator(state: 42)
        let home: [Int64] = [343, 214, 203, 105, 44, 37, 32, 31, 28, 21, 21, 15].map { $0 * 1_000_000 }
        return [
            ("home", items(home)),
            ("equal", items(Array(repeating: 5_000_000, count: 30))),
            ("giant", items([900_000_000_000] + (1...20).map { Int64($0) * 1_000_000 })),
            ("single", items([42])),
            ("pair", items([10, 10])),
            ("full", items((1...49).map { Int64(50 - $0) * 7_000_000 })),
            ("random", items((0..<49).map { _ in Int64(pow(10, Double.random(in: 3...9, using: &random))) })),
        ]
    }()

    static func items(_ sizes: [Int64]) -> [Item] {
        sizes.enumerated().map { Item(id: Int32($0.offset + 1), size: $0.element) }
    }

    // MARK: Picking

    @Test func capKeepsTheLargestAndGroupsTheRestLast() {
        let children = Self.items((1...60).map { Int64($0) * 1_000_000 })
        let picked = SphereLayout.pick(children)
        let grouped = 60 - SphereLayout.cap
        #expect(picked.items.count == SphereLayout.cap + 1)
        #expect(picked.groupedCount == grouped)
        #expect(picked.groupedSize == (1...grouped).reduce(Int64(0)) { $0 + Int64($1) * 1_000_000 })
        // The group (more than most shown) still comes last.
        #expect(picked.items.last == SphereLayout.Item(id: SphereLayout.groupID, size: picked.groupedSize))
        let shown = Array(picked.items.dropLast())
        #expect(Set(shown.map(\.size)) == Set(((grouped + 1)...60).map { Int64($0) * 1_000_000 }))
        #expect(shown == shown.sorted(by: SphereLayout.largestFirst))
    }

    @Test func aGroupOfOneIsShownAsItself() {
        let count = SphereLayout.cap + 1
        let picked = SphereLayout.pick(Self.items((1...count).map { 1_000 + Int64($0) }))
        #expect(picked.items.count == count)
        #expect(picked.groupedCount == 0 && picked.groupedSize == 0)
        #expect(!picked.items.contains { $0.id == SphereLayout.groupID })
    }

    @Test func specksJoinTheGroupAndEmptyItemsAreLeftOut() {
        let children = Self.items([1_000_000_000, 400_000_000, 1_000, 2_000, 3_000, 0])
        let picked = SphereLayout.pick(children)
        #expect(picked.items.map(\.id) == [1, 2, SphereLayout.groupID])
        #expect(picked.groupedCount == 3 && picked.groupedSize == 6_000)
        #expect(SphereLayout.pick([]).items.isEmpty)
        #expect(SphereLayout.pick(Self.items([0, 0])).items.isEmpty)
    }

    /// Specks are judged against the largest child, not the folder: 500 equal files are no specks.
    @Test func manyEqualChildrenStillFillTheMap() {
        let picked = SphereLayout.pick(Self.items(Array(repeating: 4_096, count: 500)))
        #expect(picked.items.count == SphereLayout.cap + 1)
        #expect(picked.groupedCount == 500 - SphereLayout.cap && picked.items.last?.id == SphereLayout.groupID)
    }

    // MARK: Packing

    static let aspects = [1.0, 1.35, 1.8, 0.7]

    /// The spheres as the resting camera sees them, in layout order. With the focal length equal to the
    /// eye distance and the origin at zero, screen units are world units at the camera target's depth.
    static func atRest(_ spheres: [SphereLayout.Sphere]) -> [ProjectedSphere] {
        SphereProjector(frame: CGRect(x: -1, y: -1, width: 2, height: 2), focal: SphereCamera.restingDistance, origin: .zero)
            .project(spheres, camera: .resting)
            .sorted { $0.index < $1.index }
    }

    static func distribution(_ name: String) throws -> [Item] {
        try #require(distributions.first { $0.0 == name }).1
    }

    @Test(arguments: distributions.map(\.0), aspects)
    func spheresFollowTheGoldenSpiralLargestFirst(_ name: String, aspect: Double) throws {
        let items = try Self.distribution(name)
        let spheres = SphereLayout.layout(items, aspect: aspect)
        let discs = Self.atRest(spheres)
        try #require(discs.count == items.count) // every sphere in front of the eye
        // Descending size along the spiral, the largest in the middle of the view.
        #expect(spheres.map(\.id) == items.sorted(by: SphereLayout.largestFirst).map(\.id))
        #expect(abs(discs[0].center.x) < 1e-9 && abs(discs[0].center.y) < 1e-9)
        // Each next sphere turns the golden angle clockwise from 12 o'clock, and works outwards: it's never
        // more than its own width nearer the middle than any sphere before it (near edges, in spiral units).
        let stretch = SphereLayout.stretch(for: aspect)
        var furthest = 0.0
        for k in discs.indices.dropFirst() {
            let x = Double(discs[k].center.x) / stretch, y = -Double(discs[k].center.y) // unstretched, y up
            let turn = remainder(atan2(x, y) - SphereLayout.heading(k), 2 * .pi)
            #expect(abs(turn) < 1e-6, "\(name): sphere \(k) is off the spiral")
            let angle = SphereLayout.heading(k)
            let along = (pow(stretch * sin(angle), 2) + pow(cos(angle), 2)).squareRoot()
            let width = Double(discs[k].radius) / along
            let edge = (x * x + y * y).squareRoot() - width
            #expect(edge >= furthest - 2 * width - 1e-9, "\(name): sphere \(k) jumps in towards the middle")
            furthest = max(furthest, edge)
        }
        if discs.count > 2 { // the first at 12 o'clock, the next one clockwise from it
            #expect(abs(discs[1].center.x) < 1e-9 && discs[1].center.y < 0 && discs[2].center.x > 0)
        }
    }

    @Test func smallerItemsComeLastAndNeverOutgrowTheMiddle() {
        let items = [Item(id: SphereLayout.groupID, size: 9_000_000_000), Item(id: 1, size: 1_000_000_000),
                     Item(id: 2, size: 500_000_000), Item(id: 3, size: 20_000_000)]
        let spheres = SphereLayout.layout(items, aspect: 1.4)
        #expect(spheres.map(\.id) == [1, 2, 3, SphereLayout.groupID])
        #expect(abs(spheres[3].radius - spheres[0].radius) < 1e-12)
        let discs = Self.atRest(spheres)
        let middle = discs[0].center
        let distances = discs.map { hypot($0.center.x - middle.x, $0.center.y - middle.y) }
        #expect(distances.last == distances.max()) // outermost
    }

    /// Gaps between every pair of discs at rest (the space between their edges), and each disc's smallest.
    static func gapsAtRest(_ discs: [ProjectedSphere]) -> (pairs: [(Int32, Int32, Double)], nearest: [Double]) {
        var pairs: [(Int32, Int32, Double)] = []
        var nearest = [Double](repeating: .infinity, count: discs.count)
        for a in discs.indices {
            for b in discs.indices where b > a {
                let between = Double(hypot(discs[a].center.x - discs[b].center.x, discs[a].center.y - discs[b].center.y)
                                     - discs[a].radius - discs[b].radius)
                pairs.append((discs[a].id, discs[b].id, between))
                nearest[a] = min(nearest[a], between)
                nearest[b] = min(nearest[b], between)
            }
        }
        return (pairs, nearest)
    }

    /// Nothing covers anything at rest: every pair of discs is apart by at least the gap.
    @Test(arguments: distributions.map(\.0), aspects)
    func noSphereCoversAnotherAtRest(_ name: String, aspect: Double) throws {
        let discs = Self.atRest(SphereLayout.layout(try Self.distribution(name), aspect: aspect))
        let space = SphereLayout.gap * Double(discs.first?.radius ?? 0)
        for (a, b, between) in Self.gapsAtRest(discs).pairs {
            #expect(between >= space * (1 - 1e-6), "\(name): \(a) and \(b) touch or overlap at rest")
        }
    }

    /// Spheres of similar sizes pack snugly: nearly every one sits about one gap from a neighbour.
    @Test(arguments: ["home", "equal", "full"], aspects)
    func spacingIsEven(_ name: String, aspect: Double) throws {
        let discs = Self.atRest(SphereLayout.layout(try Self.distribution(name), aspect: aspect))
        let space = SphereLayout.gap * Double(discs[0].radius)
        let snug = Self.gapsAtRest(discs).nearest.filter { $0 <= space * 1.6 }.count
        #expect(Double(snug) >= Double(discs.count) * 0.9, "\(name): only \(snug) of \(discs.count) sit snugly")
    }

    @Test(arguments: distributions.map(\.0), aspects)
    func noTwoSpheresOverlapInSpace(_ name: String, aspect: Double) throws {
        let spheres = SphereLayout.layout(try Self.distribution(name), aspect: aspect)
        for a in spheres.indices {
            for b in spheres.indices where b > a {
                let distance = (spheres[a].center - spheres[b].center).length
                #expect(distance > spheres[a].radius + spheres[b].radius, "\(name): \(spheres[a].id) and \(spheres[b].id) overlap")
            }
        }
    }

    @Test(arguments: distributions.map(\.0), aspects)
    func cloudFitsTheUnitSphereOnAGentleDome(_ name: String, aspect: Double) throws {
        let spheres = SphereLayout.layout(try Self.distribution(name), aspect: aspect)
        let reach = spheres.map { $0.center.length + $0.radius }.max() ?? 0
        #expect(reach <= 1 + 1e-12 && reach > 0.99, "\(name): reaches \(reach)")
        // The middle is in front; further out is further back (z falls with the distance from the axis).
        let byDistance = spheres.sorted { hypot($0.center.x, $0.center.y) < hypot($1.center.x, $1.center.y) }
        for (inner, outer) in zip(byDistance, byDistance.dropFirst()) {
            #expect(outer.center.z <= inner.center.z + 1e-12)
        }
        if spheres.count > 6 { // deep enough to show when turned, shallow enough to read as one composition
            let depth = spheres[0].center.z - (spheres.map(\.center.z).min() ?? 0)
            #expect(depth > 0.15 && depth < 0.6, "\(name): dome depth \(depth)")
        }
    }

    @Test func layoutIsDeterministicWhateverTheInputOrder() throws {
        for (_, items) in Self.distributions {
            let first = SphereLayout.layout(items, aspect: 1.6)
            #expect(SphereLayout.layout(items, aspect: 1.6) == first)
            var random = SeededGenerator(state: 7)
            #expect(SphereLayout.layout(items.shuffled(using: &random), aspect: 1.6) == first)
            #expect(SphereLayout.layout(items.reversed(), aspect: 1.6) == first)
        }
    }

    @Test func volumeFollowsSize() throws {
        let spheres = SphereLayout.layout(try Self.distribution("random"))
        let largest = try #require(spheres.first)
        for a in spheres {
            for b in spheres where a.size > b.size {
                #expect(a.radius >= b.radius)
            }
            // Above the floor, volume ∝ bytes: (r / R)³ = size / largest size.
            let relative = a.radius / largest.radius
            if relative > SphereLayout.minimumRadius + 1e-9 {
                #expect(abs(pow(relative, 3) - Double(a.size) / Double(largest.size)) < 1e-9)
            } else {
                #expect(abs(relative - SphereLayout.minimumRadius) < 1e-9)
            }
        }
    }

    @Test func emptyInputGivesNoSpheres() {
        #expect(SphereLayout.layout([]).isEmpty)
        #expect(SphereLayout.layout(Self.items([0])).isEmpty)
        let one = SphereLayout.layout(Self.items([5]))
        #expect(one.count == 1 && one[0].center.x == 0 && one[0].center.y == 0)
        #expect(abs(one[0].center.length + one[0].radius - 1) < 1e-3)
    }

    // MARK: Projection

    static let views = [CGSize(width: 520, height: 330), CGSize(width: 660, height: 420), CGSize(width: 400, height: 600),
                        CGSize(width: 1_100, height: 640)]

    static func bounds(_ disc: ProjectedSphere) -> CGRect {
        CGRect(x: disc.center.x - disc.radius, y: disc.center.y - disc.radius, width: disc.radius * 2, height: disc.radius * 2)
    }

    /// At rest the cloud fills the view (touching two opposite sides) and is centred in it.
    @Test(arguments: views)
    func fittedCloudFillsTheViewAtRest(_ size: CGSize) throws {
        let frame = CGRect(origin: CGPoint(x: 12, y: 30), size: size)
        for (name, items) in Self.distributions {
            let spheres = SphereLayout.layout(items, aspect: size.width / size.height)
            let projector = SphereProjector.fitting(spheres, in: frame)
            let box = projector.project(spheres, camera: .resting).map(Self.bounds).reduce(CGRect.null) { $0.union($1) }
            #expect(frame.insetBy(dx: -0.5, dy: -0.5).contains(box), "\(name) leaves the view")
            #expect(abs(box.width - frame.width) < 0.5 || abs(box.height - frame.height) < 0.5, "\(name) doesn't fill the view")
            #expect(abs(box.midX - frame.midX) < 0.5 && abs(box.midY - frame.midY) < 0.5, "\(name) isn't centred")
        }
    }

    /// With orbit bounds, it still fills most of the view at rest, and turning it keeps it inside them.
    @Test(arguments: views)
    func fittedCloudStaysInsideTheStageWhileOrbiting(_ size: CGSize) throws {
        let frame = CGRect(origin: CGPoint(x: 22, y: 22), size: size)
        let stage = frame.insetBy(dx: -22, dy: -22)
        for (name, items) in Self.distributions {
            let spheres = SphereLayout.layout(items, aspect: size.width / size.height)
            let projector = SphereProjector.fitting(spheres, in: frame, orbitBounds: stage)
            let rest = projector.project(spheres, camera: .resting).map(Self.bounds).reduce(CGRect.null) { $0.union($1) }
            #expect(frame.insetBy(dx: -0.5, dy: -0.5).contains(rest), "\(name) leaves the view at rest")
            #expect(max(rest.width / frame.width, rest.height / frame.height) > 0.8, "\(name) is too small at rest")
            var camera = SphereCamera.resting
            for degrees in stride(from: 0.0, to: 360, by: 7) {
                camera.yaw = degrees * .pi / 180
                for disc in projector.project(spheres, camera: camera) {
                    #expect(stage.insetBy(dx: -0.5, dy: -0.5).contains(Self.bounds(disc)), "\(name) at \(degrees)° leaves the stage")
                }
            }
        }
    }

    @Test func nearerSpheresAreLargerAndDrawnLast() {
        let spheres = [
            SphereLayout.Sphere(id: 1, size: 1, center: SIMD3(0, 0, 0), radius: 0.2),
            SphereLayout.Sphere(id: 2, size: 1, center: SIMD3(0.3, 0, 0.6), radius: 0.2), // towards the eye
            SphereLayout.Sphere(id: 3, size: 1, center: SIMD3(-0.3, 0, -0.6), radius: 0.2), // away from it
        ]
        let projector = SphereProjector(frame: CGRect(x: 0, y: 0, width: 400, height: 300), focal: 500)
        let camera = SphereCamera(yaw: 0, pitch: 0, distance: 3)
        let discs = projector.project(spheres, camera: camera)
        #expect(discs.map(\.id) == [3, 1, 2]) // far → near
        #expect(discs.map(\.depth) == discs.map(\.depth).sorted(by: >))
        let byID = Dictionary(uniqueKeysWithValues: discs.map { ($0.id, $0) })
        #expect(byID[2]!.radius > byID[1]!.radius && byID[1]!.radius > byID[3]!.radius)
        // The camera target lands on the frame's centre; +x is right.
        #expect(byID[1]!.center == CGPoint(x: 200, y: 150))
        #expect(abs(byID[1]!.radius - 500 * 0.2 / 3) < 1e-9)
        #expect(byID[2]!.center.x > 200 && byID[3]!.center.x < 200)
    }

    @Test func orbitingTurnsTheCloudAndPitchShowsItFromAbove() {
        let front = SphereLayout.Sphere(id: 1, size: 1, center: SIMD3(0, 0, 0.5), radius: 0.1)
        let projector = SphereProjector(frame: CGRect(x: 0, y: 0, width: 400, height: 400), focal: 400)
        // A quarter turn moves the front sphere to the side; half a turn puts it at the back.
        let side = projector.project([front], camera: SphereCamera(yaw: .pi / 2, pitch: 0, distance: 3))[0]
        #expect(side.center.x > 200 && abs(side.depth - 3) < 1e-9)
        let back = projector.project([front], camera: SphereCamera(yaw: .pi, pitch: 0, distance: 3))[0]
        #expect(abs(back.depth - 3.5) < 1e-9)
        // Seen from above, the front of the cloud drops below the centre.
        let above = projector.project([front], camera: SphereCamera(yaw: 0, pitch: 0.5, distance: 3))[0]
        #expect(above.center.y > 200)
    }

    @Test func cameraClampsPitchAndZoom() {
        var camera = SphereCamera.resting
        camera.orbit(yaw: 10, pitch: 5)
        #expect(camera.pitch == SphereCamera.pitchLimit && camera.yaw == SphereCamera.resting.yaw + 10)
        camera.orbit(yaw: 0, pitch: -50)
        #expect(camera.pitch == -SphereCamera.pitchLimit)
        camera.setZoom(100)
        #expect(abs(camera.zoom - SphereCamera.zoomRange.upperBound) < 1e-12)
        camera.setZoom(0)
        #expect(abs(camera.zoom - SphereCamera.zoomRange.lowerBound) < 1e-12)
    }

    @Test func spheresAroundOrBehindTheEyeAreNotDrawn() {
        let spheres = [
            SphereLayout.Sphere(id: 1, size: 1, center: SIMD3(0, 0, 0), radius: 0.5),
            SphereLayout.Sphere(id: 2, size: 1, center: SIMD3(0, 0, 2.9), radius: 0.3), // the eye is inside it
            SphereLayout.Sphere(id: 3, size: 1, center: SIMD3(0, 0, 4), radius: 0.2), // behind the eye
        ]
        let projector = SphereProjector(frame: CGRect(x: 0, y: 0, width: 300, height: 300), focal: 300)
        #expect(projector.project(spheres, camera: SphereCamera(yaw: 0, pitch: 0, distance: 3)).map(\.id) == [1])
    }

    // MARK: Labels

    /// M26 P16: the allocation-free label-cover test answers exactly as the point-by-point one did.
    @Test(arguments: distributions.map(\.0))
    func labelCoverMatchesThePointByPointTest(_ name: String) throws {
        let items = try #require(Self.distributions.first { $0.0 == name }).1
        let spheres = SphereLayout.layout(SphereLayout.pick(items).items, aspect: 1.6)
        let frame = CGRect(x: 22, y: 22, width: 900, height: 560)
        let projector = SphereProjector.fitting(spheres, in: frame, orbitBounds: frame.insetBy(dx: -16, dy: -16))
        func reference(_ disc: ProjectedSphere, _ nearer: ArraySlice<ProjectedSphere>) -> Bool {
            guard disc.radius >= 22 else { return false }
            let points = [-0.72, -0.36, 0, 0.36, 0.72].flatMap { x in
                [-0.16, 0.28].map { y in CGPoint(x: disc.center.x + disc.radius * x, y: disc.center.y + disc.radius * y) }
            }
            return nearer.contains { front in points.contains { front.contains($0) } }
        }
        var checked = 0
        for yaw in stride(from: 0.0, to: 2 * .pi, by: .pi / 9) {
            for pitch in [-0.9, -0.3, 0, 0.4, 1.0] {
                for distance in [3.0, 5.2, 7.4] {
                    let discs = projector.project(spheres, camera: SphereCamera(yaw: yaw, pitch: pitch, distance: distance))
                    for (order, disc) in discs.enumerated() {
                        let nearer = discs[(order + 1)...]
                        #expect(SphereProjector.labelCovered(disc, by: nearer, minimumRadius: 22) == reference(disc, nearer))
                        checked += 1
                    }
                }
            }
        }
        #expect(checked > 0)
    }

    // MARK: Hit-testing

    @Test func hitTestReturnsTheFrontMostSphere() {
        let spheres = [
            SphereLayout.Sphere(id: 1, size: 1, center: SIMD3(0, 0, -0.5), radius: 0.5), // big, at the back
            SphereLayout.Sphere(id: 2, size: 1, center: SIMD3(0.2, 0, 0.5), radius: 0.2), // small, in front
        ]
        let projector = SphereProjector(frame: CGRect(x: 0, y: 0, width: 400, height: 400), focal: 600)
        let discs = projector.project(spheres, camera: SphereCamera(yaw: 0, pitch: 0, distance: 3))
        let front = discs.first { $0.id == 2 }!
        let back = discs.first { $0.id == 1 }!
        #expect(back.contains(front.center)) // they overlap on screen
        #expect(SphereProjector.hitTest(front.center, in: discs)?.id == 2)
        #expect(SphereProjector.hitTest(CGPoint(x: back.center.x - back.radius * 0.8, y: back.center.y), in: discs)?.id == 1)
        #expect(SphereProjector.hitTest(CGPoint(x: 2, y: 2), in: discs) == nil)
        // Turned half way round, the small sphere is behind and the big one wins.
        let turned = projector.project(spheres, camera: SphereCamera(yaw: .pi, pitch: 0, distance: 3))
        let small = turned.first { $0.id == 2 }!
        #expect(SphereProjector.hitTest(small.center, in: turned)?.id == 1)
    }
}
