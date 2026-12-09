import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// The client never waits indefinitely: timeouts, connections that close mid-call, listeners that never start, and the
/// status check that gates every request. Everything runs over in-process anonymous listeners whose exported object is
/// scripted here; no daemon is registered, loaded or run.
@Suite("HelperTimeout", .serialized)
struct HelperTimeoutTests {
    /// How the scripted helper answers one operation.
    enum Answer: Sendable {
        case reply(HelperReply)
        /// Keeps the reply block and never calls it.
        case silent
        /// Closes the connection from the helper's side while the call is open.
        case invalidate
    }

    final class ScriptedHelper: NSObject, NSXPCListenerDelegate, HelperXPCProtocol, @unchecked Sendable {
        let listener = NSXPCListener.anonymous()
        private let lock = NSLock()
        private var held: [@Sendable (Data) -> Void] = []
        private var seen: [HelperOperation] = []
        private let answer: @Sendable (HelperOperation) -> Answer

        init(resume: Bool = true, answer: @escaping @Sendable (HelperOperation) -> Answer) {
            self.answer = answer
            super.init()
            listener.delegate = self
            if resume { listener.resume() }
        }

        var operations: [HelperOperation] { lock.withLock { seen } }

        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            connection.exportedInterface = NSXPCInterface(with: HelperXPCProtocol.self)
            connection.exportedObject = self
            connection.resume()
            return true
        }

        func perform(_ request: Data, withReply reply: @escaping @Sendable (Data) -> Void) {
            guard let operation = HelperWire.decodeRequest(request)?.operation else {
                return reply(HelperWire.encode(.refused("unreadable")))
            }
            lock.withLock { seen.append(operation) }
            switch answer(operation) {
            case .reply(let value): reply(HelperWire.encode(value))
            case .silent: lock.withLock { held.append(reply) }
            case .invalidate: NSXPCConnection.current()?.invalidate()
            }
        }

        func close() {
            listener.invalidate()
            lock.withLock { held.removeAll() }
        }

        func client(_ deadlines: HelperDeadlines = HelperTimeoutTests.fast,
                    expectation: HelperExpectation = HelperExpectation()) -> HelperXPCClient {
            HelperXPCClient(endpoint: listener.endpoint, deadlines: deadlines, expectation: expectation)
        }
    }

    static let fast = HelperDeadlines(connect: 0.5, move: 1.0, admin: 1.0, statusCache: 30)

    static func statusReply(version: Int = HelperConstants.protocolVersion, build: String? = nil,
                            accepted: Bool = true) -> HelperReply {
        HelperReply(status: .ok, message: "Ready.",
                    info: HelperStatusInfo(protocolVersion: version, build: build, appPath: "/Applications/Housekeeper.app",
                                           accepted: accepted, uid: getuid(), note: accepted ? nil : "not you"))
    }

    /// Answers status like a healthy helper, and every other operation with `other`.
    static func healthy(then other: Answer) -> @Sendable (HelperOperation) -> Answer {
        { operation in if case .status = operation { .reply(statusReply()) } else { other } }
    }

    /// Runs blocking client work on a GCD thread and measures it.
    static func timed<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> (T, Double) {
        await runBlocking {
            let start = ContinuousClock.now
            let value = work()
            let elapsed = ContinuousClock.now - start
            return (value, Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
        }
    }

    // MARK: Timeouts

    @Test func aHelperThatNeverAnswersTimesOutAtTheConnectDeadline() async {
        let helper = ScriptedHelper { _ in .silent }
        defer { helper.close() }
        let client = helper.client()
        let (reply, elapsed) = await Self.timed { client.perform(HelperRequest(.flushDNS)) }
        #expect(reply.status == .failed)
        #expect(reply.message.contains("didn't answer"))
        #expect(elapsed >= 0.4 && elapsed < 3, "status check bounded by the connect deadline, took \(elapsed)")
        #expect(helper.operations == [.status]) // the request itself was never sent
        #expect(client.health() == .notResponding(HelperCallFailure.timedOut(0.5).message)) // cached
    }

    @Test func aRequestThatNeverGetsAReplyTimesOutAtItsOwnDeadline() async {
        let helper = ScriptedHelper(answer: Self.healthy(then: .silent))
        defer { helper.close() }
        let client = helper.client()
        let move = HelperRequest(.moveToTrash(path: "/Library/Caches/x", allowedRoot: "/Library/Caches"))
        let (reply, elapsed) = await Self.timed { client.perform(move) }
        #expect(reply.status == .failed)
        #expect(reply.message.contains("didn't answer within 1 seconds") && reply.message.contains("check the \(TrashWording.name)"))
        #expect(elapsed >= 0.9 && elapsed < 4, "move deadline, took \(elapsed)")
        // The failure is remembered: the rest of a batch fails at once, without sending anything.
        let (again, quick) = await Self.timed { client.perform(move) }
        #expect(again.status == .failed && quick < 0.3)
        #expect(helper.operations.filter { $0 != .status }.count == 1)
    }

    @Test func aListenerThatNeverStartsTimesOut() async {
        let helper = ScriptedHelper(resume: false) { _ in .reply(Self.statusReply()) }
        defer { helper.close() }
        let client = helper.client()
        let (health, elapsed) = await Self.timed { client.checkHealth() }
        #expect(!health.isConnected)
        #expect(elapsed >= 0.4 && elapsed < 3, "took \(elapsed)")
    }

    // MARK: Closed connections

    @Test func aConnectionClosedMidCallResolvesAtOnce() async {
        let helper = ScriptedHelper(answer: Self.healthy(then: .invalidate))
        defer { helper.close() }
        let client = helper.client(HelperDeadlines(connect: 2, move: 20, admin: 20, statusCache: 30))
        let (reply, elapsed) = await Self.timed { client.perform(HelperRequest(.reindexSpotlight)) }
        #expect(reply.status == .failed)
        #expect(reply.message.contains("closed the connection") || reply.message.contains("stopped"))
        #expect(elapsed < 5, "an invalidated connection must not wait for the 20 s deadline, took \(elapsed)")
        if case .notResponding = client.health() {} else { Issue.record("expected not responding") }
    }

    @Test func pendingCallsResolveOnceWhateverArrivesLater() {
        let call = PendingCall()
        call.resolve(.failure(.interrupted))
        call.resolve(.success(Data("late".utf8)))
        call.resolve(.failure(.invalidated))
        #expect(call.wait(seconds: 0) == .failure(.interrupted))
        let unanswered = PendingCall()
        #expect(unanswered.wait(seconds: 0.05) == .failure(.timedOut(0.05)))
        unanswered.resolve(.success(Data()))
        #expect(unanswered.wait(seconds: 0) == .failure(.timedOut(0.05)))
    }

    @Test func connectionErrorsMapToHealth() {
        let interrupted = HelperCallFailure(NSError(domain: NSCocoaErrorDomain, code: NSXPCConnectionInterrupted))
        let invalid = HelperCallFailure(NSError(domain: NSCocoaErrorDomain, code: NSXPCConnectionInvalid))
        let notOurs = HelperCallFailure(NSError(domain: NSCocoaErrorDomain, code: 4102))
        #expect(interrupted == .interrupted && invalid == .invalidated && notOurs == .notThisCopysHelper)
        #expect(!interrupted.health.isConnected && !invalid.health.isConnected)
        if case .needsReinstall = notOurs.health {} else { Issue.record("a helper that isn't this copy's needs reinstalling") }
    }

    // MARK: Status

    @Test func aHealthyHelperIsCheckedOnceThenTrustedBriefly() async {
        let helper = ScriptedHelper(answer: Self.healthy(then: .reply(.ok("done"))))
        defer { helper.close() }
        let client = helper.client()
        for _ in 0..<3 { #expect(await runBlocking { client.perform(HelperRequest(.flushDNS)) } == .ok("done")) }
        #expect(helper.operations == [.status, .flushDNS, .flushDNS, .flushDNS])
        client.forgetHealth()
        _ = await runBlocking { client.perform(HelperRequest(.flushDNS)) }
        #expect(helper.operations.filter { $0 == .status }.count == 2)
    }

    @Test func aVersionMismatchNeedsReinstallAndNothingIsSent() async {
        let helper = ScriptedHelper { operation in
            if case .status = operation { .reply(Self.statusReply(version: 1)) } else { .reply(.ok("should not run")) }
        }
        defer { helper.close() }
        let client = helper.client()
        let health = await runBlocking { client.checkHealth() }
        guard case .needsReinstall(let reason) = health else { Issue.record("got \(health)"); return }
        #expect(reason.contains("version 1") && reason.contains("/Applications/Housekeeper.app"))
        #expect(await runBlocking { client.perform(HelperRequest(.flushDNS)) }.status == .failed)
        #expect(helper.operations == [.status])
    }

    @Test func expectationsClassifyStatusReplies() {
        let expected = HelperExpectation(build: "97", uid: getuid())
        #expect(expected.evaluate(Self.statusReply(build: "97")).isConnected)
        #expect(expected.evaluate(Self.statusReply()).isConnected) // a helper outside a bundle has no build to compare
        guard case .needsReinstall(let other) = expected.evaluate(Self.statusReply(build: "95")) else {
            Issue.record("build mismatch"); return
        }
        #expect(other.contains("build 95") && other.contains("build 97"))
        // A helper from before `status` refuses it as unreadable.
        if case .needsReinstall = expected.evaluate(.refused("The helper couldn't read that request.")) {} else {
            Issue.record("an older helper needs reinstalling")
        }
        #expect(expected.evaluate(Self.statusReply(accepted: false)) == .notResponding("not you"))
        let otherUser = HelperReply(status: .ok, message: "", info: HelperStatusInfo(
            protocolVersion: HelperConstants.protocolVersion, build: nil, appPath: nil, accepted: true, uid: getuid() + 1))
        #expect(!expected.evaluate(otherUser).isConnected)
    }

    @Test func theRealServiceAnswersStatusWithItsBuild() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let service = HelperService(validator: fx.helperValidator, executor: HelperXPCTests.StubExecutor(),
                                    about: HelperAbout(build: "95", appPath: "/Applications/Old Housekeeper.app"))
        let status = try #require(HelperWire.encode(HelperRequest(.status, version: 1)))
        // Any version may ask (so an app of another version learns why it can't use this helper).
        let reply = HelperWire.decodeReply(await service.handle(status, from: fx.requester))
        #expect(reply.info == HelperStatusInfo(protocolVersion: HelperConstants.protocolVersion, build: "95",
                                               appPath: "/Applications/Old Housekeeper.app", accepted: true, uid: getuid()))
        let health = HelperExpectation(build: "97").evaluate(reply)
        guard case .needsReinstall(let reason) = health else { Issue.record("got \(health)"); return }
        #expect(reason.contains("Old Housekeeper.app"))
        // Status-only connections: status says not accepted, everything else is refused before validation.
        let anonymous = HelperWire.decodeReply(await service.handle(status, from: nil))
        #expect(anonymous.info?.accepted == false && anonymous.info?.uid == nil)
        let flush = try #require(HelperWire.encode(HelperRequest(.flushDNS)))
        #expect(HelperWire.decodeReply(await service.handle(flush, from: nil)).status == .refused)
        // `status` is never executed.
        #expect(fx.validate(.status).isRefused)
    }

    @Test func deadlinesFollowTheOperation() {
        let deadlines = HelperDeadlines.standard
        #expect(deadlines.connect == 5 && deadlines.seconds(for: .status) == 5)
        #expect(deadlines.seconds(for: .moveToTrash(path: "/a", allowedRoot: "/")) == 60)
        #expect(deadlines.seconds(for: .restore(trashed: "/a", original: "/b", allowedRoot: "/")) == 60)
        for admin in [HelperOperation.flushDNS, .reindexSpotlight, .forgetPackageReceipt(id: "x"),
                      .thinLocalSnapshots(bytes: 1), .removeWiFiNetwork(ssid: "x"),
                      .bootoutAndTrashLaunchDaemon(label: "x", plist: "/x")] {
            #expect(deadlines.seconds(for: admin) == 120)
        }
    }

    /// Source check: the app never uses the synchronous proxy (it has no timeout).
    @Test func noSynchronousProxyInTheApp() throws {
        let sources = HelperBundleTests.repo.appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        #expect(!files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("synchronousRemoteObjectProxy"), "\(file.lastPathComponent)")
        }
    }
}
