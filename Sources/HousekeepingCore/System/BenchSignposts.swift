import os

/// Minimal signposts for baseline and regression profiling (WP1).
/// Release builds emit only static phase/module names and never log file paths or dev tokens.
public enum BenchSignposts {
    public typealias Interval = OSSignpostIntervalState
    public static let signposter = OSSignposter(subsystem: "app.housekeeping.core", category: "bench")

    public static func begin(_ name: StaticString) -> Interval {
        signposter.beginInterval(name, id: signposter.makeSignpostID())
    }

    public static func end(_ name: StaticString, _ state: OSSignpostIntervalState) {
        signposter.endInterval(name, state)
    }

    public static func event(_ name: StaticString) {
        signposter.emitEvent(name, id: signposter.makeSignpostID())
    }
}
