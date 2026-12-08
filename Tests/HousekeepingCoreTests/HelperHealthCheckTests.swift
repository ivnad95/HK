import Foundation
import Testing
@testable import HousekeepingCore

/// The install health check as a state machine: fake registration, probe, unregister and clock. Nothing touches
/// launchd or SMAppService.
@Suite("HelperHealthCheck")
struct HelperHealthCheckTests {
    /// Scripted effects with a virtual clock: probes and sleeps advance it.
    final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var clock = 0.0
        private var answers: [HelperHealth]
        private(set) var probes = 0
        private(set) var unregisters = 0
        let registration: HelperRegistration
        let probeCost: Double
        let unregisterError: String?

        init(_ registration: HelperRegistration, answers: [HelperHealth], probeCost: Double = 2, unregisterError: String? = nil) {
            self.registration = registration
            self.answers = answers
            self.probeCost = probeCost
            self.unregisterError = unregisterError
        }

        var now: Double { lock.withLock { clock } }
        var probeCount: Int { lock.withLock { probes } }
        var unregisterCount: Int { lock.withLock { unregisters } }

        var check: HelperHealthCheck {
            HelperHealthCheck(
                budget: 10, interval: 1,
                registration: { self.registration },
                probe: {
                    self.lock.withLock {
                        self.probes += 1
                        self.clock += self.probeCost
                        return self.answers.count > 1 ? self.answers.removeFirst() : self.answers[0]
                    }
                },
                unregister: { self.lock.withLock { self.unregisters += 1 }; return self.unregisterError },
                now: { self.now },
                sleep: { seconds in self.lock.withLock { self.clock += seconds } })
        }
    }

    static let silent = HelperHealth.notResponding("HouseKeeper's helper didn't answer within 2 seconds.")
    static let info = HelperStatusInfo(protocolVersion: HelperConstants.protocolVersion, build: "97", appPath: nil,
                                       accepted: true, uid: 501)

    @Test func registeredButSilentIsUnregisteredAfterTheBudget() async {
        let script = Script(.enabled, answers: [Self.silent])
        let outcome = await script.check.afterRegister()
        #expect(outcome == .silentUnregistered(reason: Self.silent.message, unregisterError: nil))
        #expect(script.unregisterCount == 1)
        #expect(script.probeCount == 4) // 2 s probes + 1 s pauses within the 10 s budget
        #expect(script.now <= 11)
    }

    @Test func aFailedUnregisterIsReported() async {
        let script = Script(.enabled, answers: [Self.silent], unregisterError: "Operation not permitted")
        #expect(await script.check.afterRegister()
                == .silentUnregistered(reason: Self.silent.message, unregisterError: "Operation not permitted"))
    }

    @Test func aHelperThatAnswersLateIsKept() async {
        let script = Script(.enabled, answers: [Self.silent, Self.silent, .connected(Self.info)])
        #expect(await script.check.afterRegister() == .connected(Self.info))
        #expect(script.probeCount == 3 && script.unregisterCount == 0)
    }

    @Test func aMismatchIsReportedNotUnregistered() async {
        let script = Script(.enabled, answers: [.needsReinstall("build 95")])
        #expect(await script.check.afterRegister() == .needsReinstall("build 95"))
        #expect(script.unregisterCount == 0 && script.probeCount == 1)
    }

    @Test func waitingForApprovalIsNeitherProbedNorUnregistered() async {
        let script = Script(.requiresApproval, answers: [Self.silent])
        #expect(await script.check.afterRegister() == .waitingForApproval)
        #expect(await script.check.atLaunch() == .waitingForApproval)
        #expect(script.probeCount == 0 && script.unregisterCount == 0)
    }

    @Test func notRegisteredIsNeitherProbedNorUnregistered() async {
        let script = Script(.notRegistered, answers: [Self.silent])
        #expect(await script.check.afterRegister() == .notRegistered)
        #expect(await script.check.atLaunch() == .notRegistered)
        #expect(script.probeCount == 0 && script.unregisterCount == 0)
    }

    @Test func atLaunchASilentHelperIsReportedOnceAndKept() async {
        let script = Script(.enabled, answers: [Self.silent])
        #expect(await script.check.atLaunch() == .silent(Self.silent.message))
        #expect(script.probeCount == 1 && script.unregisterCount == 0)
        let healthy = Script(.enabled, answers: [.connected(Self.info)])
        #expect(await healthy.check.atLaunch() == .connected(Self.info))
        let stale = Script(.enabled, answers: [.needsReinstall("other copy")])
        #expect(await stale.check.atLaunch() == .needsReinstall("other copy"))
    }

    @Test func aSlowProbeStillEndsWithinTheBudget() async {
        let script = Script(.enabled, answers: [Self.silent], probeCost: 6)
        #expect(await script.check.afterRegister() == .silentUnregistered(reason: Self.silent.message, unregisterError: nil))
        #expect(script.probeCount == 2 && script.now <= 13)
    }
}
