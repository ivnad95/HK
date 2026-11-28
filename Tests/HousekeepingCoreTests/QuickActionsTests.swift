import Foundation
import Testing
@testable import HousekeepingCore

/// M17 menu-bar quick actions: Free Up RAM (purge), Quit Idle Apps and Flush DNS. Commands only ever reach stubs.
@Suite("Quick actions")
struct QuickActionsTests {
    final class Helper: PrivilegedHelping, @unchecked Sendable {
        private let lock = NSLock()
        private var received: [HelperOperation] = []
        var operations: [HelperOperation] { lock.withLock { received } }
        func perform(_ request: HelperRequest) -> HelperReply {
            lock.withLock { received.append(request.operation) }
            return HelperReply(status: .ok, message: "")
        }
    }

    // MARK: Free Up RAM

    @Test func freeUpRAMRunsOnlyMacOSPurgeWithNoArguments() throws {
        let steps = MaintenancePlanner.steps(for: .freeMemory, estimates: MaintenanceEstimates())
        #expect(steps == [.admin([SystemCommand("/usr/sbin/purge", [])])])
        #expect(steps.first?.commands == HelperCommands.purgeMemory)
        #expect(HelperOperation.operations(for: try #require(steps.first)) == [.purgeMemory])
        #expect(MaintenanceCatalog.info(.freeMemory).needsAdmin)
    }

    @Test func freeUpRAMGoesThroughTheHelperWhenOnAndThePasswordPromptOtherwise() async throws {
        let step = try #require(MaintenancePlanner.steps(for: .freeMemory, estimates: MaintenanceEstimates()).first)
        let helper = Helper()
        let runner = RecordingCommandRunner()
        let route = HelperRoute(helper)
        let changer = SystemChanger(runner: runner, simulate: false, helper: route)
        #expect(changer.runsThroughHelper(step))
        #expect(await changer.perform(step, confirmed: UserConfirmation()).isSuccess)
        #expect(helper.operations == [.purgeMemory] && runner.calls.isEmpty)

        route.use(nil)
        #expect(!changer.runsThroughHelper(step))
        _ = await changer.perform(step, confirmed: UserConfirmation())
        #expect(runner.calls == [[AdministratorScript.osascript, "-e",
                                  "do shell script \"/usr/sbin/purge\" with administrator privileges"]])
    }

    @Test func developmentRootsSimulateInsteadOfRunning() async throws {
        let runner = RecordingCommandRunner()
        let helper = Helper()
        let changer = SystemChanger(runner: runner, simulate: true, helper: HelperRoute(helper))
        for task in [MaintenanceTaskID.freeMemory, .flushDNS] {
            let step = try #require(MaintenancePlanner.steps(for: task, estimates: MaintenanceEstimates()).first)
            guard case .simulated = await changer.perform(step, confirmed: UserConfirmation()) else {
                Issue.record("\(task) should be simulated"); continue
            }
        }
        #expect(runner.calls.isEmpty && helper.operations.isEmpty)
    }

    @Test func purgeRequestsCarryTheNewProtocolVersion() throws {
        let request = HelperRequest(.purgeMemory)
        #expect(request.version == 3 && HelperConstants.protocolVersion == 3)
        let decoded = try JSONDecoder().decode(HelperRequest.self, from: JSONEncoder().encode(request))
        #expect(decoded == request && decoded.operation.name == "purgeMemory")
        #expect(HelperDeadlines.standard.seconds(for: .purgeMemory) == HelperDeadlines.standard.seconds(for: .flushDNS))
    }

    @Test func reliefIsMeasuredNotClaimed() {
        let gb: UInt64 = 1 << 30
        let before = MemoryFigures(physical: 48 * gb, app: 13 * gb, wired: 9 * gb, compressed: 18 * gb, cached: 6 * gb)
        let after = MemoryFigures(physical: 48 * gb, app: 13 * gb, wired: 9 * gb, compressed: 18 * gb, cached: gb / 2)
        let relief = MemoryRelief(before: before, after: after)
        #expect(relief.cacheDropped == 6 * gb - gb / 2)
        #expect(relief.freeGained == relief.cacheDropped)
        #expect(relief.summary.hasPrefix("Dropped 5.5 GB of cached files."))

        // macOS refilled the cache faster than it was dropped: no negative numbers, no claim.
        let refilled = MemoryRelief(before: after, after: before)
        #expect(refilled.cacheDropped == 0 && refilled.freeGained == 0)
        #expect(refilled.summary.hasPrefix("macOS had little cached"))
        let tiny = MemoryFigures(physical: 48 * gb, app: 13 * gb, wired: 9 * gb, compressed: 18 * gb, cached: 6 * gb - (10 << 20))
        #expect(MemoryRelief(before: before, after: tiny).summary.hasPrefix("macOS had little cached"))
    }

    // MARK: Quit Idle Apps

    static func app(_ pid: Int32, _ id: String?, _ name: String, _ kind: RunningAppInfo.Kind = .regular,
                    terminated: Bool = false, launched: Date? = nil) -> RunningAppInfo {
        RunningAppInfo(pid: pid, bundleID: id, name: name, kind: kind, isTerminated: terminated, launchDate: launched)
    }

    @Test func idleAppsAreRegularAppsNobodySwitchedToForHalfAnHour() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let now = start.addingTimeInterval(3 * 3600)
        var activity = AppActivity(watchingSince: start)
        activity.activated(10, at: now.addingTimeInterval(-5 * 60))        // used 5 min ago
        activity.activated(11, at: now.addingTimeInterval(-40 * 60))       // 40 min ago
        activity.activated(12, at: now.addingTimeInterval(-2 * 3600))      // 2 h ago
        let running = [
            Self.app(10, "com.example.recent", "Recent"),
            Self.app(11, "com.example.idle", "Idle Small"),
            Self.app(12, "com.example.big", "Idle Big"),
            Self.app(13, "com.example.menu", "Menu Extra", .accessory),
            Self.app(14, "com.example.agent", "Agent", .prohibited),
            Self.app(15, "com.apple.finder", "Finder"),
            Self.app(16, AppIdentity.defaultBundleID, "Housekeeper"),
            Self.app(17, "com.example.front", "Frontmost"),
            Self.app(18, "com.example.gone", "Gone", terminated: true),
            Self.app(19, "com.apple.Music", "Music"),                       // never seen in front: counts from watching
            Self.app(20, "com.example.new", "Just Launched", launched: now.addingTimeInterval(-10 * 60)),
            Self.app(99, "com.example.me", "Me"),
        ]
        let footprints: [Int32: UInt64] = [10: 900, 11: 100, 12: 800, 19: 500, 20: 700]
        let idle = IdleApps.find(running, activity: activity, footprints: footprints, frontmost: 17,
                                 ownBundleID: "com.example.me", ownPID: 99, now: now)
        #expect(idle.map(\.app.name) == ["Idle Big", "Music", "Idle Small"])
        let expected: [TimeInterval] = [7_200, 10_800, 2_400] // 2 h, 3 h (never seen: since watching began), 40 min
        #expect(idle.map(\.unused) == expected)
        // Music may be playing while you work elsewhere: listed, not ticked.
        #expect(IdleApps.defaultSelection(idle) == [12, 11])
    }

    @Test func nothingIsIdleBeforeHousekeeperHasWatchedLongEnough() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let activity = AppActivity(watchingSince: start)
        let running = [Self.app(11, "com.example.old", "Opened Yesterday", launched: start.addingTimeInterval(-86_400))]
        #expect(IdleApps.find(running, activity: activity, footprints: [:], frontmost: nil, ownBundleID: nil, ownPID: 1,
                              now: start.addingTimeInterval(20 * 60)).isEmpty)
        #expect(IdleApps.find(running, activity: activity, footprints: [:], frontmost: nil, ownBundleID: nil, ownPID: 1,
                              now: start.addingTimeInterval(31 * 60)).map(\.app.pid) == [11])
    }

    @Test func activityIsForgottenWhenAnAppQuits() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var activity = AppActivity(watchingSince: start)
        activity.activated(5, at: start.addingTimeInterval(600))
        #expect(activity.wasSeen(5))
        #expect(activity.unused(5, launched: nil, now: start.addingTimeInterval(900)) == 300)
        activity.forget(5) // a new process could reuse the PID
        #expect(!activity.wasSeen(5))
        #expect(activity.unused(5, launched: start.addingTimeInterval(800), now: start.addingTimeInterval(900)) == 100)
        #expect(activity.unused(6, launched: nil, now: start.addingTimeInterval(-60)) == 0) // never negative
    }

    @Test func durationsReadNaturally() {
        let minutes: String = IdleApps.duration(2_700)
        let hours: String = IdleApps.duration(7_800)
        #expect(minutes.hasPrefix("45"))
        #expect(hours.hasPrefix("2"))
        #expect(!IdleApps.duration(0).isEmpty)
    }
}
