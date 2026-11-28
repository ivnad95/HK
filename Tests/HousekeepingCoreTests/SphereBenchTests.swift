import CoreGraphics
import Foundation
import Testing
@testable import HousekeepingCore

/// M26 P15–P17, P25: micro-benchmarks behind `HK_BENCH=1` (numbers in the test log, nothing asserted but sanity).
/// Run: `HK_BENCH=1 swift test --filter SphereBenchTests`.
@Suite("Sphere map benchmarks", .enabled(if: ProcessInfo.processInfo.environment["HK_BENCH"] == "1"))
struct SphereBenchTests {
    static let count = 200

    /// 200 spheres packed as the map packs them (bypassing the 40-sphere cap: the worst case asked for).
    static let spheres: [SphereLayout.Sphere] = {
        var random = SeededGenerator(state: 7)
        let items = (0..<count).map { SphereLayout.Item(id: Int32($0 + 1), size: Int64(pow(10, Double.random(in: 4...9, using: &random)))) }
        return SphereLayout.layout(items, aspect: 1.6)
    }()

    static let frame = CGRect(x: 22, y: 22, width: 1156, height: 734)
    static let bounds = CGRect(x: 6, y: 6, width: 1188, height: 788)

    static func time(_ reps: Int, _ work: () -> Void) -> Double {
        let clock = ContinuousClock()
        let elapsed = clock.measure { for _ in 0..<reps { work() } }
        return Double(elapsed.components.attoseconds) / 1e12 / Double(reps) + Double(elapsed.components.seconds) * 1e6 / Double(reps)
    }

    @Test func fittingPerCall() {
        let spheres = Self.spheres
        var projector = SphereProjector(frame: .zero, focal: 0)
        let micros = Self.time(20) { projector = SphereProjector.fitting(spheres, in: Self.frame, orbitBounds: Self.bounds) }
        print("BENCH fitting(\(spheres.count) spheres, 72 orientations): \(Int(micros)) µs per call; focal \(Int(projector.focal))")
        #expect(projector.focal > 0)
    }

    @Test func projectPerFrame() {
        let spheres = Self.spheres
        let projector = SphereProjector.fitting(spheres, in: Self.frame, orbitBounds: Self.bounds)
        var camera = SphereCamera.resting
        camera.orbit(yaw: 0.6, pitch: 0.3)
        var discs: [ProjectedSphere] = []
        let micros = Self.time(200) { discs = projector.project(spheres, camera: camera) }
        print("BENCH project(\(spheres.count)): \(Int(micros)) µs per frame; \(discs.count) discs")
        #expect(discs.count == spheres.count)
    }

    /// The label-cover test as shipped before M26: ten `CGPoint`s allocated per sphere, every nearer sphere tried.
    static func labelCoveredBefore(_ disc: ProjectedSphere, by nearer: ArraySlice<ProjectedSphere>) -> Bool {
        guard disc.radius >= 22 else { return false }
        let r = disc.radius
        let points = [-0.72, -0.36, 0, 0.36, 0.72].flatMap { x in
            [-0.16, 0.28].map { y in CGPoint(x: disc.center.x + r * x, y: disc.center.y + r * y) }
        }
        return nearer.contains { front in points.contains { front.contains($0) } }
    }

    @Test func labelCoverPerFrame() {
        let spheres = Self.spheres
        let projector = SphereProjector.fitting(spheres, in: Self.frame, orbitBounds: Self.bounds)
        var camera = SphereCamera.resting
        camera.orbit(yaw: 0.6, pitch: 0.3)
        let discs = projector.project(spheres, camera: camera)
        var before = 0
        let microsBefore = Self.time(200) {
            before = 0
            for (order, disc) in discs.enumerated() where Self.labelCoveredBefore(disc, by: discs[(order + 1)...]) { before += 1 }
        }
        var after = 0
        let microsAfter = Self.time(200) {
            after = 0
            for (order, disc) in discs.enumerated()
            where SphereProjector.labelCovered(disc, by: discs[(order + 1)...], minimumRadius: 22) { after += 1 }
        }
        print("BENCH labelCovered (\(discs.count) discs): before \(Int(microsBefore)) µs, after \(Int(microsAfter)) µs per frame; \(before)/\(after) covered")
        #expect(before == after)
    }

    @Test func byteFormatterPerCall() {
        let sizes = (0..<Self.count).map { Int64($0) * 7_340_032 + 1_234 }
        var sink = 0
        let perCall = Self.time(50) {
            for size in sizes { sink &+= ByteCountFormatter.string(fromByteCount: size, countStyle: .file).utf8.count }
        }
        let shared = ByteCountFormatter()
        shared.countStyle = .file
        let oneInstance = Self.time(50) {
            for size in sizes { sink &+= shared.string(fromByteCount: size).utf8.count }
        }
        print("BENCH Format.bytes × \(Self.count): class method \(Int(perCall)) µs, one formatter \(Int(oneInstance)) µs")
        #expect(sink > 0)
    }

    /// What `SpaceLensModel.init` did on the main thread before M26 P25 (read-only: this Mac's firmlinks and volumes).
    @Test func lensModelInitIO() {
        let roots = Roots.system
        for run in 1...3 {
            let micros = Self.time(1) {
                _ = FirmlinkMap.system().rebased(roots)
                _ = SpaceTargets.available(roots: roots)
            }
            print("BENCH SpaceLensModel.init I/O run \(run): \(Int(micros)) µs")
        }
    }
}
