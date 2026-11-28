import Foundation
import Testing
@testable import HousekeepingCore

/// The real XPC path (encode → NSXPCConnection → listener → service → validator → executor → reply) over an
/// in-process anonymous listener. The executor is a stub, so nothing is run or moved; no daemon is involved.
@Suite("HelperXPC", .serialized)
struct HelperXPCTests {
    final class StubExecutor: HelperExecuting, @unchecked Sendable {
        private let lock = NSLock()
        private var received: [ValidatedOperation] = []
        var operations: [ValidatedOperation] { lock.withLock { received } }

        func execute(_ operation: ValidatedOperation, for requester: HelperRequester) async -> HelperReply {
            lock.withLock { received.append(operation) }
            return HelperReply(status: .ok, message: "stub", trashedPath: "/stub/trashed", originalPath: "/stub/original", bytes: 7)
        }
    }

    final class Server {
        let listener = NSXPCListener.anonymous()
        let delegate: HelperListenerDelegate
        let executor = StubExecutor()

        init(_ fx: Fixture, requirement: String? = nil, acceptRequester: Bool = true) {
            let requester = fx.requester
            delegate = HelperListenerDelegate(service: HelperService(validator: fx.helperValidator, executor: executor)) { _ in
                acceptRequester ? requester : nil
            }
            if let requirement { listener.setConnectionCodeSigningRequirement(requirement) }
            listener.delegate = delegate
            listener.resume()
        }

        deinit { listener.invalidate() }

        /// Blocks a GCD thread, not a test-pool thread, while the (bounded) client waits.
        func send(_ operation: HelperOperation, clientRequirement: String? = nil) async -> HelperReply {
            let client = HelperXPCClient(endpoint: listener.endpoint, requirement: clientRequirement)
            return await runBlocking { client.perform(HelperRequest(operation)) }
        }

        /// Sends bytes that aren't a well-formed request, the way a hostile client could (no status check first).
        func sendRaw(_ data: Data) async -> HelperReply {
            let endpoint = listener.endpoint
            return await runBlocking {
                let connection = NSXPCConnection(listenerEndpoint: endpoint)
                connection.remoteObjectInterface = NSXPCInterface(with: HelperXPCProtocol.self)
                connection.resume()
                defer { connection.invalidate() }
                let call = PendingCall()
                let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                    call.resolve(.failure(HelperCallFailure(error)))
                } as? HelperXPCProtocol
                proxy?.perform(data) { reply in call.resolve(.success(reply)) }
                switch call.wait(seconds: 10) {
                case .success(let reply): return HelperWire.decodeReply(reply)
                case .failure(let failure): return .failed(failure.message)
                }
            }
        }
    }

    @Test func roundTripReachesTheExecutor() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let server = Server(fx)
        let reply = await server.send(.flushDNS)
        #expect(reply == HelperReply(status: .ok, message: "stub", trashedPath: "/stub/trashed", originalPath: "/stub/original", bytes: 7))
        #expect(server.executor.operations == [.run(HelperCommands.flushDNS)])
    }

    @Test func movesAreValidatedBeforeTheExecutor() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let server = Server(fx)
        try fx.file("/Library/Caches/com.example/blob")
        try fx.file("/Library/Preferences/com.example.plist")
        let caches = fx.path("/Library/Caches")
        #expect(await server.send(.moveToTrash(path: "\(caches)/com.example", allowedRoot: caches)).status == .ok)
        let refused = await server.send(.moveToTrash(path: fx.path("/Library/Preferences/com.example.plist"), allowedRoot: caches))
        #expect(refused.status == .refused)
        let alsoRefused = await server.send(.forgetPackageReceipt(id: "com.apple.pkg.Core"))
        #expect(alsoRefused.status == .refused)
        #expect(server.executor.operations == [.move(HelperMovePlan(location: "\(caches)/com.example", root: caches, kind: .files))])
    }

    @Test func malformedMessagesAreRefused() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let server = Server(fx)
        #expect(await server.sendRaw(Data("{nope".utf8)).status == .refused)
        #expect(await server.sendRaw(Data(#"{"version":1,"operation":{"remove":{"path":"/"}}}"#.utf8)).status == .refused)
        #expect(await server.sendRaw(Data(#"{"version":1,"operation":{"terminate":{"pid":1}}}"#.utf8)).status == .refused)
        #expect(await server.sendRaw(Data(repeating: 0x20, count: 70_000)).status == .refused)
        #expect(server.executor.operations.isEmpty)
    }

    /// M14: a requester that isn't the console user may only ask for status (which says so); nothing else runs.
    @Test func connectionsFromUnknownUsersMayOnlyAskForStatus() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let server = Server(fx, acceptRequester: false)
        let reply = await server.send(.flushDNS)
        #expect(reply.status == .failed)
        #expect(reply.message.contains("person using this Mac"))
        let status = await server.sendRaw(try #require(HelperWire.encode(HelperRequest(.status))))
        #expect(status.info?.accepted == false)
        let direct = await server.sendRaw(try #require(HelperWire.encode(HelperRequest(.flushDNS))))
        #expect(direct.status == .refused)
        #expect(server.executor.operations.isEmpty)
    }

    @Test func theClientCodeSigningRequirementIsEnforced() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let impostor = "identifier \"app.housekeeping.mac\" and cdhash H\"\(String(repeating: "00", count: 20))\""
        #expect(HelperCodeRequirement.isValid(impostor))
        let server = Server(fx, requirement: impostor)
        let reply = await server.send(.flushDNS)
        #expect(reply.status == .failed)
        #expect(server.executor.operations.isEmpty)
    }

    @Test func aClientMeetingTheRequirementIsServed() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let own = try #require(HelperCodeRequirement.identityOfRunningCode())
        let requirement = try #require(HelperCodeRequirement.requirement(identifier: own.identifier, for: own))
        let server = Server(fx, requirement: requirement)
        #expect(await server.send(.reindexSpotlight).status == .ok)
        #expect(server.executor.operations == [.run(HelperCommands.reindexSpotlight)])
        // The app's side: an answer from a helper that doesn't meet the app's requirement is not accepted. (XPC checks
        // the peer when the reply arrives, so the app treats the step as failed; the server-side requirement above is
        // what keeps foreign clients from being served at all.)
        let wrongHelper = "identifier \"app.housekeeping.helper\" and cdhash H\"\(String(repeating: "11", count: 20))\""
        #expect(await server.send(.reindexSpotlight, clientRequirement: wrongHelper).status == .failed)
        #expect(server.executor.operations == [.run(HelperCommands.reindexSpotlight)]) // M14: refused at the status check
        let client = HelperXPCClient(endpoint: server.listener.endpoint, requirement: wrongHelper)
        let health = await runBlocking { client.checkHealth() }
        if case .needsReinstall = health {} else { Issue.record("a helper that isn't this copy's needs reinstalling: \(health)") }
    }
}
