import Foundation

/// A small, lock-protected generation counter for asynchronous work. Callers advance it when a new
/// request supersedes the old one and refuse to publish or act on a result whose token is no longer
/// current. This keeps a slow scan from overwriting a newer scan's state.
public final class RequestEpoch: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0

    public init() {}

    /// Starts a new generation and returns its token.
    @discardableResult
    public func advance() -> UInt64 {
        lock.withLock {
            value &+= 1
            return value
        }
    }

    public func isCurrent(_ token: UInt64) -> Bool {
        lock.withLock { token == value }
    }

    public var current: UInt64 { lock.withLock { value } }
}
