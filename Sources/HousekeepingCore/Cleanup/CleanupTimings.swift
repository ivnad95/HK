import Foundation

/// M26 (P6): seconds each Cleanup category took, by category ID. Always logged (debug, names only); the bench
/// hands one to `CleanupScanner.timings` to read the table back.
public final class CleanupTimings: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: [String: Double] = [:]

    public init() {}

    func record(_ id: String, _ duration: Duration) {
        let value = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        lock.withLock { seconds[id] = value }
        coreLog.debug("cleanup category \(id, privacy: .public): \(value, format: .fixed(precision: 3), privacy: .public) s")
    }

    /// Slowest first.
    public var table: [(id: String, seconds: Double)] {
        lock.withLock { seconds.map { (id: $0.key, seconds: $0.value) } }.sorted { $0.seconds > $1.seconds }
    }
}
