#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import AppKit
import os
import QuartzCore

/// Frame pacing while the sphere map turns (dev only, `HK_AUTOPILOT=spaceLens:orbit`): a display link
/// turns the cloud at a steady 40°/s, first drawn as still spheres are (one view each, real Liquid
/// Glass), then as the map draws itself while moving (one canvas). Each frame's interval is recorded; a frame counts as late
/// when it took more than 1.5 refresh periods. Results go to the log (category `space-lens-bench`).
@MainActor
final class SphereOrbitBench: NSObject {
    private static let log = Logger(subsystem: "app.housekeeping", category: "space-lens-bench")
    private static var running: SphereOrbitBench?

    private let stage: SphereStage
    private var link: CADisplayLink?
    private var passes: [(name: String, glass: Bool)] = [("views with real glass", true), ("canvas (as shipped)", false)]
    private var current: (name: String, glass: Bool)?
    private var started: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var intervals: [Double] = []
    private var refresh: Double = 1.0 / 60
    private static let seconds = 6.0

    private init(stage: SphereStage) {
        self.stage = stage
    }

    static func start(stage: SphereStage) {
        guard running == nil, let view = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })?.contentView else { return }
        let bench = SphereOrbitBench(stage: stage)
        running = bench
        let link = view.displayLink(target: bench, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        bench.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        if current == nil {
            guard !passes.isEmpty else { finish(); return }
            current = passes.removeFirst()
            stage.keepsGlassWhileMoving = current?.glass ?? false
            started = link.timestamp
            last = link.timestamp
            intervals = []
            refresh = max(1.0 / 240, link.targetTimestamp - link.timestamp)
            return
        }
        intervals.append(link.timestamp - last)
        last = link.timestamp
        let elapsed = link.timestamp - started
        // 40°/s ≈ 82 pt/s of drag.
        stage.drag(by: CGSize(width: elapsed * 82, height: sin(elapsed * 1.3) * 30))
        guard elapsed >= Self.seconds else { return }
        stage.endDrag(velocity: .zero, reduceMotion: true)
        report()
        current = nil
    }

    private func report() {
        guard let current, !intervals.isEmpty else { return }
        let sorted = intervals.sorted()
        let late = intervals.filter { $0 > refresh * 1.5 }.count
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let line = String(format: "%@: %d frames, %.1f fps, refresh %.1f Hz, p95 %.1f ms, worst %.1f ms, late %d (%.1f%%)",
                          current.name, intervals.count, 1 / mean, 1 / refresh, p95 * 1000, (sorted.last ?? 0) * 1000,
                          late, Double(late) * 100 / Double(intervals.count))
        Self.log.notice("\(line, privacy: .public)")
    }

    private func finish() {
        link?.invalidate()
        link = nil
        stage.keepsGlassWhileMoving = false
        Self.running = nil
        Self.log.notice("orbit benchmark done")
    }
}
#endif
