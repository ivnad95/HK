import Foundation
import os

private let clientLog = Logger(subsystem: "app.housekeeping", category: "helper-client")

/// Why a call got no usable reply. Each one resolves the call at once; none of them waits.
public enum HelperCallFailure: Error, Sendable, Equatable {
    /// No answer before the deadline (e.g. launchd can't start the helper and keeps the message queued).
    case timedOut(Double)
    /// The helper process went away during the call.
    case interrupted
    /// The connection closed: the service isn't there, or the helper refused this client.
    case invalidated
    /// The process that answered doesn't meet the requirement this copy of Housekeeper puts on its helper.
    case notThisCopysHelper
    case other(String)

    init(_ error: any Error) {
        let error = error as NSError
        guard error.domain == NSCocoaErrorDomain else { self = .other(error.localizedDescription); return }
        switch error.code {
        case NSXPCConnectionInterrupted: self = .interrupted
        case NSXPCConnectionInvalid: self = .invalidated
        case 4102: self = .notThisCopysHelper // NSXPCConnectionCodeSigningRequirementFailure (macOS 13+)
        default: self = .other(error.localizedDescription)
        }
    }

    public var message: String {
        switch self {
        case .timedOut(let seconds):
            "HouseKeeper's helper didn't answer within \(Int(seconds.rounded())) seconds."
        case .interrupted:
            "HouseKeeper's helper stopped while it was working."
        case .invalidated:
            "HouseKeeper's helper closed the connection: macOS couldn't start it, or it doesn't accept this copy of HouseKeeper."
        case .notThisCopysHelper:
            "The helper that answered isn't the one inside this copy of HouseKeeper."
        case .other(let detail):
            "Couldn't reach HouseKeeper's helper: \(detail)"
        }
    }

    public var health: HelperHealth {
        self == .notThisCopysHelper ? .needsReinstall(message) : .notResponding(message)
    }
}

/// Client side, used by the app. One short-lived connection per request (the root process quits when idle), sent
/// through the asynchronous proxy; the caller waits for the first of reply, error, interruption, invalidation or the
/// deadline, so it never waits indefinitely. Requests other than `status` go out only after a status check (cached for
/// `deadlines.statusCache`) says the helper is connected; a failed call marks it not responding, so the rest of a batch
/// fails fast instead of waiting out each deadline. Call off the main thread (TrashService already runs detached).
public final class HelperXPCClient: PrivilegedHelping, @unchecked Sendable {
    public let deadlines: HelperDeadlines
    public let expectation: HelperExpectation
    private let makeConnection: @Sendable () -> NSXPCConnection
    private let onHealthChange: (@Sendable (HelperHealth) -> Void)?
    private let lock = NSLock()
    private var cached: (health: HelperHealth, date: Date)?

    public init(deadlines: HelperDeadlines = .standard, expectation: HelperExpectation = .current,
                onHealthChange: (@Sendable (HelperHealth) -> Void)? = nil,
                makeConnection: @escaping @Sendable () -> NSXPCConnection) {
        self.deadlines = deadlines
        self.expectation = expectation
        self.onHealthChange = onHealthChange
        self.makeConnection = makeConnection
    }

    /// The installed daemon of this flavour. `helperRequirement` (when known) makes the app refuse a helper that isn't
    /// its own.
    public static func system(identity: HelperIdentity, helperRequirement: String?, deadlines: HelperDeadlines = .standard,
                              expectation: HelperExpectation = .current,
                              onHealthChange: (@Sendable (HelperHealth) -> Void)? = nil) -> HelperXPCClient {
        let service = identity.machServiceName
        return HelperXPCClient(deadlines: deadlines, expectation: expectation, onHealthChange: onHealthChange) {
            let connection = NSXPCConnection(machServiceName: service, options: .privileged)
            if let helperRequirement { connection.setCodeSigningRequirement(helperRequirement) }
            return connection
        }
    }

    /// An in-process listener (tests).
    public convenience init(endpoint: NSXPCListenerEndpoint, requirement: String? = nil,
                            deadlines: HelperDeadlines = .standard, expectation: HelperExpectation = HelperExpectation()) {
        self.init(deadlines: deadlines, expectation: expectation) {
            let connection = NSXPCConnection(listenerEndpoint: endpoint)
            if let requirement { connection.setCodeSigningRequirement(requirement) }
            return connection
        }
    }

    // MARK: PrivilegedHelping

    public func perform(_ request: HelperRequest) -> HelperReply {
        if case .status = request.operation {
            switch send(request, deadline: deadlines.connect) {
            case .success(let reply): return reply
            case .failure(let failure): return .failed(failure.message)
            }
        }
        let current = health()
        guard current.isConnected else {
            return .failed("\(current.message) Nothing was sent to it; check it in Settings › General.")
        }
        switch send(request, deadline: deadlines.seconds(for: request.operation)) {
        case .success(let reply):
            return reply
        case .failure(let failure):
            store(failure.health)
            clientLog.error("\(request.operation.name, privacy: .public) got no reply: \(failure.message, privacy: .public)")
            let caveat: String = switch request.operation {
            case .moveToTrash, .restore, .bootoutAndTrashLaunchDaemon: " It may still have finished; check the \(TrashWording.name)."
            default: ""
            }
            return .failed(failure.message + caveat)
        }
    }

    /// Cached for `deadlines.statusCache`; otherwise a fresh check bounded by `deadlines.connect`.
    public func health() -> HelperHealth {
        let fresh = lock.withLock { () -> HelperHealth? in
            guard let cached, Date().timeIntervalSince(cached.date) < deadlines.statusCache else { return nil }
            return cached.health
        }
        return fresh ?? checkHealth()
    }

    /// Asks the helper now (ignores the cache) and remembers the answer.
    @discardableResult
    public func checkHealth(deadline: Double? = nil) -> HelperHealth {
        let health: HelperHealth = switch send(HelperRequest(.status), deadline: deadline ?? deadlines.connect) {
        case .success(let reply): expectation.evaluate(reply)
        case .failure(let failure): failure.health
        }
        store(health)
        return health
    }

    /// Forgets the cached status (e.g. after Repair), so the next request checks again.
    public func forgetHealth() { lock.withLock { cached = nil } }

    private func store(_ health: HelperHealth) {
        let changed = lock.withLock { () -> Bool in
            defer { cached = (health, Date()) }
            return cached?.health != health
        }
        if changed {
            if !health.isConnected { clientLog.notice("helper: \(health.message, privacy: .public)") }
            onHealthChange?(health)
        }
    }

    // MARK: One call

    /// Sends one request on its own connection and waits at most `deadline` seconds for the outcome.
    func send(_ request: HelperRequest, deadline: Double) -> Result<HelperReply, HelperCallFailure> {
        guard let data = HelperWire.encode(request) else { return .failure(.other("The request couldn't be encoded.")) }
        let call = PendingCall()
        let connection = makeConnection()
        connection.remoteObjectInterface = NSXPCInterface(with: HelperXPCProtocol.self)
        connection.interruptionHandler = { call.resolve(.failure(.interrupted)) }
        connection.invalidationHandler = { call.resolve(.failure(.invalidated)) }
        connection.resume()
        defer { connection.invalidate() } // drops whatever is still queued for this call
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in call.resolve(.failure(HelperCallFailure(error))) }
        guard let helper = proxy as? HelperXPCProtocol else { return .failure(.other("The helper's interface isn't available.")) }
        helper.perform(data) { reply in call.resolve(.success(reply)) }
        return call.wait(seconds: deadline).map(HelperWire.decodeReply)
    }
}

/// One request in flight: the first of reply, connection error, interruption, invalidation or deadline wins; later
/// ones are ignored.
final class PendingCall: @unchecked Sendable {
    private let lock = NSLock()
    private let done = DispatchSemaphore(value: 0)
    private var outcome: Result<Data, HelperCallFailure>?

    func resolve(_ value: Result<Data, HelperCallFailure>) {
        let first = lock.withLock { () -> Bool in
            guard outcome == nil else { return false }
            outcome = value
            return true
        }
        if first { done.signal() }
    }

    func wait(seconds: Double) -> Result<Data, HelperCallFailure> {
        if done.wait(timeout: .now() + max(0, seconds)) == .timedOut { resolve(.failure(.timedOut(seconds))) }
        return lock.withLock { outcome ?? .failure(.timedOut(seconds)) }
    }
}
