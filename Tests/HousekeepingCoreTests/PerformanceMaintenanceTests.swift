import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Performance · maintenance")
struct PerformanceMaintenanceTests {
    static let uid = getuid()

    func estimates(mail: URL? = URL(fileURLWithPath: "/Users/me/Library/Mail/V10/MailData/Envelope Index")) -> MaintenanceEstimates {
        var estimates = MaintenanceEstimates()
        estimates.purgeableBytes = 5_000_000_000
        estimates.snapshots = ["com.apple.TimeMachine.2026-10-17-210623.local"]
        estimates.mailIndex = mail
        return estimates
    }

    // MARK: Exact commands

    @Test func exactCommandsPerTask() {
        let e = estimates()
        func invocation(_ task: MaintenanceTaskID) -> [[String]] {
            MaintenancePlanner.steps(for: task, estimates: e, uid: 501).map { [$0.invocation.executable] + $0.invocation.arguments }
        }
        #expect(invocation(.flushDNS) == [["/usr/bin/osascript", "-e",
            "do shell script \"/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder\" with administrator privileges"]])
        #expect(invocation(.freeMemory) == [["/usr/bin/osascript", "-e",
            "do shell script \"/usr/sbin/purge\" with administrator privileges"]])
        #expect(invocation(.reindexSpotlight) == [["/usr/bin/osascript", "-e",
            "do shell script \"/usr/bin/mdutil -E /\" with administrator privileges"]])
        #expect(invocation(.resetHomePermissions) == [["/usr/bin/osascript", "-e",
            "do shell script \"/usr/sbin/diskutil resetUserPermissions / 501\" with administrator privileges"]])
        #expect(invocation(.freePurgeable) == [["/usr/bin/tmutil", "thinlocalsnapshots", "/", "5000000000", "4"]])
        #expect(invocation(.thinSnapshots) == [["/usr/bin/tmutil", "thinlocalsnapshots", "/", "1000000000000000", "4"]])
        #expect(invocation(.speedUpMail) == [["/usr/bin/sqlite3", "/Users/me/Library/Mail/V10/MailData/Envelope Index", "VACUUM;"]])
    }

    @Test func tasksWithoutWorkHaveNoCommands() {
        let empty = MaintenanceEstimates()
        #expect(MaintenancePlanner.steps(for: .freePurgeable, estimates: empty).isEmpty)
        #expect(MaintenancePlanner.steps(for: .thinSnapshots, estimates: empty).isEmpty)
        #expect(MaintenancePlanner.steps(for: .speedUpMail, estimates: empty).isEmpty)
    }

    @Test func adminScriptQuotesArguments() {
        let wrapped = AdministratorScript.wrap([SystemCommand("/usr/sbin/networksetup",
                                                      ["-removepreferredwirelessnetwork", "en0", "Café \"Guest\" it's"])])
        #expect(wrapped.arguments == ["-e",
            "do shell script \"/usr/sbin/networksetup -removepreferredwirelessnetwork en0 'Café \\\"Guest\\\" it'\\\\''s'\" with administrator privileges"])
    }

    // MARK: Running through the stub (only with a confirmation)

    @Test func confirmedTaskRunsExactlyOnceAndRecordsLastRun() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner()
        let store = MaintenanceStore(roots: fx.roots)
        let task = MaintenanceRunner(changer: SystemChanger(runner: runner, simulate: false), store: store)
        let outcome = await task.run(.flushDNS, estimates: estimates(), confirmed: UserConfirmation()) { [] }
        #expect(outcome.isSuccess)
        #expect(runner.calls == [["/usr/bin/osascript", "-e",
            "do shell script \"/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder\" with administrator privileges"]])
        #expect(store.lastRun(.flushDNS) != nil)
        #expect(store.lastRun(.reindexSpotlight) == nil)
    }

    @Test func mailVacuumIsBlockedWhileMailRuns() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner()
        let store = MaintenanceStore(roots: fx.roots)
        let task = MaintenanceRunner(changer: SystemChanger(runner: runner, simulate: false), store: store)
        let blocked = await task.run(.speedUpMail, estimates: estimates(), confirmed: UserConfirmation()) { ["com.apple.mail"] }
        guard case .blocked = blocked else { Issue.record("expected blocked, got \(blocked)"); return }
        #expect(runner.calls.isEmpty)
        #expect(store.lastRun(.speedUpMail) == nil)

        let ran = await task.run(.speedUpMail, estimates: estimates(), confirmed: UserConfirmation()) { ["com.apple.Safari"] }
        #expect(ran.isSuccess)
        #expect(runner.calls == [["/usr/bin/sqlite3", "/Users/me/Library/Mail/V10/MailData/Envelope Index", "VACUUM;"]])
    }

    @Test func cancelledAdminPromptIsNotARun() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner { _, _ in
            CommandResult(status: 1, stdout: "", stderr: "execution error: User canceled. (-128)")
        }
        let store = MaintenanceStore(roots: fx.roots)
        let outcome = await MaintenanceRunner(changer: SystemChanger(runner: runner, simulate: false), store: store)
            .run(.reindexSpotlight, estimates: estimates(), confirmed: UserConfirmation()) { [] }
        #expect(outcome == .cancelled)
        #expect(store.lastRun(.reindexSpotlight) == nil)
    }

    @Test func developmentRootSimulatesWithoutRunning() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner()
        let store = MaintenanceStore(roots: fx.roots)
        let outcome = await MaintenanceRunner(changer: SystemChanger(runner: runner, simulate: true), store: store)
            .run(.thinSnapshots, estimates: estimates(), confirmed: UserConfirmation()) { [] }
        guard case .simulated = outcome else { Issue.record("expected simulated"); return }
        #expect(runner.calls.isEmpty)
    }

    // MARK: Last-run persistence

    @Test func lastRunPersistsAcrossInstances() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        MaintenanceStore(roots: fx.roots).recordRun(.speedUpMail, at: date)
        let reloaded = MaintenanceStore(roots: fx.roots)
        #expect(reloaded.lastRun(.speedUpMail) == date)
        #expect(reloaded.lastError == nil)
        #expect(FileManager.default.fileExists(atPath: fx.roots.appData.appendingPathComponent("maintenance.json").path))
    }

    @Test func corruptStoreIsMovedAsideAndReported() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file(fx.roots.appData.appendingPathComponent("maintenance.json").path
            .replacingOccurrences(of: fx.root.path, with: ""), contents: Data("{nope".utf8))
        let store = MaintenanceStore(roots: fx.roots)
        store.preload() // M26: read on first use, not at init
        #expect(store.lastError != nil)
        #expect(store.lastRun(.flushDNS) == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: fx.roots.appData.path)
        #expect(names.contains { $0.hasPrefix("maintenance.corrupt-") })
    }

    // MARK: Read-only estimates

    @Test func estimatesFindMailIndexAndSnapshots() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Mail/V9/MailData/Envelope Index", bytes: 1000)
        try fx.file("~/Library/Mail/V10/MailData/Envelope Index", bytes: 9000)
        try fx.file("~/Library/Mail/V10/MailData/Envelope Index-wal", bytes: 3000)
        let runner = RecordingCommandRunner { _, args in
            args.first == "listlocalsnapshots"
                ? CommandResult(status: 0, stdout: "Snapshots for disk /:\ncom.apple.TimeMachine.2026-10-17-210623.local (dataless)\ncom.apple.TimeMachine.2026-10-17-215057.local\n", stderr: "")
                : CommandResult(status: 1, stdout: "", stderr: "")
        }
        let result = await MaintenancePlanner.estimates(roots: fx.roots, runner: runner)
        #expect(result.mailIndex?.path == fx.resolve("~/Library/Mail/V10/MailData/Envelope Index").path)
        #expect(result.mailIndexBytes >= 12_000)
        #expect(result.snapshots == ["com.apple.TimeMachine.2026-10-17-210623.local", "com.apple.TimeMachine.2026-10-17-215057.local"])
        #expect(result.purgeableBytes != nil)
        #expect(runner.calls.allSatisfy { ReadOnlyCommands.isReadOnly($0[0], Array($0.dropFirst())) })

        let states = MaintenancePlanner.states(estimates: result, store: MaintenanceStore(roots: fx.roots))
        #expect(states.count == MaintenanceTaskID.allCases.count)
        #expect(states.first { $0.id == .thinSnapshots }?.estimate == "2 local snapshots")
        #expect(states.first { $0.id == .speedUpMail }?.unavailable == nil)
    }

    @Test func lockedMailFolderNeedsFullDiskAccess() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Mail/V10/MailData/Envelope Index")
        fx.lock(fx.resolve("~/Library/Mail"))
        let result = await MaintenancePlanner.estimates(roots: fx.roots, runner: RecordingCommandRunner())
        #expect(result.mailNeedsFullDiskAccess && result.mailIndex == nil)
        let mail = MaintenancePlanner.states(estimates: result, store: MaintenanceStore(roots: fx.roots)).first { $0.id == .speedUpMail }
        #expect(mail?.needsFullDiskAccess == true && mail?.unavailable != nil)
    }

    @Test func noMailFolderMeansMailIsntSetUp() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let result = await MaintenancePlanner.estimates(roots: fx.roots, runner: RecordingCommandRunner())
        #expect(result.mailIndex == nil && !result.mailNeedsFullDiskAccess && result.snapshots.isEmpty)
    }

    @Test func everyTaskHasItsOwnExplanation() {
        let infos = MaintenanceCatalog.all
        #expect(Set(infos.map(\.title)).count == infos.count)
        #expect(infos.allSatisfy { !$0.whatItDoes.isEmpty && !$0.risks.isEmpty && !$0.whenItHelps.isEmpty })
        #expect(MaintenanceCatalog.info(.thinSnapshots).warning?.contains("deletes") == true)
        #expect(infos.filter(\.needsAdmin).map(\.id) == [.flushDNS, .freeMemory, .reindexSpotlight, .resetHomePermissions])
    }
}
