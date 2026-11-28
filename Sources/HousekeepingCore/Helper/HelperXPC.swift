import Foundation

/// Server side: exports the one-method interface and tracks open connections (the daemon quits when idle). The listener
/// itself carries the code-signing requirement, so only Housekeeper gets this far. A connection whose requester can't be
/// identified as the user at the console may only ask for `status` (which then says it isn't accepted); everything else
/// it sends is refused.
public final class HelperListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    let service: HelperService
    let requester: @Sendable (NSXPCConnection) -> HelperRequester?
    let activity: HelperActivity?

    public init(service: HelperService, activity: HelperActivity? = nil,
                requester: @escaping @Sendable (NSXPCConnection) -> HelperRequester?) {
        self.service = service
        self.requester = requester
        self.activity = activity
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let caller = requester(connection)
        if caller == nil {
            helperLog.notice("connection from pid \(connection.processIdentifier) isn't the console user: status only")
        }
        connection.exportedInterface = NSXPCInterface(with: HelperXPCProtocol.self)
        connection.exportedObject = HelperEndpoint(service: service, requester: caller)
        let activity = activity
        activity?.opened()
        connection.invalidationHandler = { activity?.closed() }
        connection.resume()
        return true
    }
}

/// The exported object: hands the JSON to the service and replies with its JSON.
final class HelperEndpoint: NSObject, HelperXPCProtocol, @unchecked Sendable {
    let service: HelperService
    /// Nil: status only.
    let requester: HelperRequester?

    init(service: HelperService, requester: HelperRequester?) {
        self.service = service
        self.requester = requester
    }

    func perform(_ request: Data, withReply reply: @escaping @Sendable (Data) -> Void) {
        let service = service
        let requester = requester
        Task { reply(await service.handle(request, from: requester)) }
    }
}

/// Counts open connections and quits the daemon after it has been idle for `idleSeconds`.
public final class HelperActivity: @unchecked Sendable {
    private let lock = NSLock()
    private var open = 0
    private var generation = 0
    private let idleSeconds: Double
    private let onIdle: @Sendable () -> Void

    public init(idleSeconds: Double = 30, onIdle: @escaping @Sendable () -> Void) {
        self.idleSeconds = idleSeconds
        self.onIdle = onIdle
    }

    public func start() { scheduleIfIdle() }

    func opened() { lock.withLock { open += 1; generation += 1 } }

    func closed() {
        lock.withLock { open = max(0, open - 1) }
        scheduleIfIdle()
    }

    private func scheduleIfIdle() {
        let ticket: Int? = lock.withLock { open == 0 ? generation : nil }
        guard let ticket else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + idleSeconds) { [self] in
            let stillIdle = lock.withLock { open == 0 && generation == ticket }
            if stillIdle { onIdle() }
        }
    }
}
