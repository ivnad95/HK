import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// `TrashService` with a stub helper: which items it routes, what the ledger records, and how Undo goes back through
/// the helper. The stub stands in for the root process inside the fixture: it briefly unlocks the read-only folder to
/// move the item into a fixture Trash, so the real Trash is never involved on the helper path.
@Suite("HelperTrashRouting", .serialized)
struct HelperTrashRoutingTests {
    final class StubHelper: PrivilegedHelping, @unchecked Sendable {
        private let lock = NSLock()
        private var received: [HelperOperation] = []
        let trash: URL
        var refuse = false

        init(trash: URL) { self.trash = trash }
        var operations: [HelperOperation] { lock.withLock { received } }

        func perform(_ request: HelperRequest) -> HelperReply {
            lock.withLock { received.append(request.operation) }
            if refuse { return .refused("Stub says no.") }
            switch request.operation {
            case .moveToTrash(let path, _), .bootoutAndTrashLaunchDaemon(_, let path):
                let destination = trash.appendingPathComponent((path as NSString).lastPathComponent).path
                guard unlocked((path as NSString).deletingLastPathComponent, { rename(path, destination) == 0 }) else {
                    return .failed("stub move failed: \(errno)")
                }
                return HelperReply(status: .ok, message: "Moved.", trashedPath: destination, originalPath: path, bytes: 4_096)
            case .restore(let trashed, let original, _):
                guard unlocked((original as NSString).deletingLastPathComponent, { rename(trashed, original) == 0 }) else {
                    return .failed("stub restore failed: \(errno)")
                }
                return .ok("Put back.")
            default:
                return .ok("")
            }
        }

        private func unlocked(_ folder: String, _ work: () -> Bool) -> Bool {
            chmod(folder, 0o755)
            defer { chmod(folder, 0o555) }
            return work()
        }
    }

    struct Setup {
        let fx: Fixture
        let stub: StubHelper
        let service: TrashService
        let ledgerURL: URL

        init(_ fx: Fixture, helperOn: Bool = true) throws {
            self.fx = fx
            stub = StubHelper(trash: try fx.dir("/stub-trash"))
            ledgerURL = fx.roots.appData.appendingPathComponent("trash-ledger.json")
            service = TrashService(pathGuard: PathGuardTests.makeGuard(fx), ledger: TrashLedger(fileURL: ledgerURL),
                                   helper: HelperRoute(helperOn ? stub : nil))
        }
    }

    /// A folder this account can't write to, standing in for a root-owned system folder.
    func lockedFolder(_ fx: Fixture, _ path: String) throws -> URL {
        let folder = try fx.dir(path)
        chmod(folder.path, 0o555)
        return folder
    }

    @Test func itemsThisAccountCantMoveGoThroughTheHelper() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx)
        try fx.file("/Library/Caches/com.example.system/blob", bytes: 3_000)
        let caches = try lockedFolder(fx, "/Library/Caches")
        defer { chmod(caches.path, 0o755) }
        let item = caches.appendingPathComponent("com.example.system")

        let outcome = s.service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
        #expect(outcome.failures.isEmpty)
        let entry = try #require(outcome.moved.first)
        #expect(entry.privileged == true)
        #expect(entry.trashed == fx.path("/stub-trash/com.example.system"))
        #expect(entry.bytes == 4_096)
        #expect(s.stub.operations == [.moveToTrash(path: item.path, allowedRoot: caches.path)])
        #expect(TrashLedger(fileURL: s.ledgerURL).all.first?.privileged == true) // persisted

        let undo = s.service.undo(batch: outcome.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == 1)
        #expect(s.stub.operations.last == .restore(trashed: entry.trashed, original: entry.original, allowedRoot: caches.path))
        #expect(try Data(contentsOf: item.appendingPathComponent("blob")).count == 3_000)
        #expect(s.service.ledger.all.isEmpty)
    }

    @Test func itemsOutsideTheAllowListNeverUseTheHelper() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx)
        try fx.file("~/Library/Caches/locked/blob")
        let caches = fx.resolve("~/Library/Caches")
        let locked = try lockedFolder(fx, "~/Library/Caches/locked")
        defer { chmod(locked.path, 0o755) }
        try fx.file("/Library/Preferences/com.example.plist")
        let preferences = try lockedFolder(fx, "/Library/Preferences")
        defer { chmod(preferences.path, 0o755) }

        let outcome = s.service.moveToTrash([
            TrashRequest(url: locked.appendingPathComponent("blob"), allowedRoot: caches),
            TrashRequest(url: preferences.appendingPathComponent("com.example.plist"), allowedRoot: preferences),
        ], module: .cleanup)
        #expect(outcome.moved.isEmpty && outcome.failures.count == 2)
        #expect(s.stub.operations.isEmpty)
    }

    @Test func otherModulesNeverUseTheHelper() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx)
        try fx.file("/Library/Caches/com.example.big/blob")
        let caches = try lockedFolder(fx, "/Library/Caches")
        defer { chmod(caches.path, 0o755) }
        for module in [ModuleID.spaceLens, .myClutter, .protection, .smartCare] {
            let outcome = s.service.moveToTrash([TrashRequest(url: caches.appendingPathComponent("com.example.big"),
                                                              allowedRoot: caches)], module: module)
            #expect(outcome.moved.isEmpty && outcome.failures.count == 1, "\(module)")
        }
        #expect(s.stub.operations.isEmpty)
    }

    @Test func withTheHelperOffNothingChanges() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx, helperOn: false)
        try fx.file("/Library/Logs/Tool/log.txt")
        let logs = try lockedFolder(fx, "/Library/Logs")
        defer { chmod(logs.path, 0o755) }
        let outcome = s.service.moveToTrash([TrashRequest(url: logs.appendingPathComponent("Tool"), allowedRoot: logs)], module: .cleanup)
        #expect(outcome.moved.isEmpty && outcome.failures.count == 1)
        #expect(PathUtils.lstatError(logs.appendingPathComponent("Tool/log.txt").path) == 0)
        #expect(s.service.ledger.all.isEmpty)
        #expect(s.stub.operations.isEmpty)
    }

    @Test func pathGuardRunsBeforeTheHelper() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx)
        try fx.file("/outside/precious")
        try fx.dir("/Library/Caches")
        try fx.symlink("/Library/Caches/escape", to: fx.path("/outside"))
        try fx.file("/Library/Caches/Old.photoslibrary/db")
        let caches = try lockedFolder(fx, "/Library/Caches")
        defer { chmod(caches.path, 0o755) }
        let outcome = s.service.moveToTrash([TrashRequest(url: caches.appendingPathComponent("escape"), allowedRoot: caches),
                                             TrashRequest(url: caches.appendingPathComponent("Old.photoslibrary"), allowedRoot: caches)],
                                            module: .cleanup)
        #expect(outcome.moved.isEmpty && outcome.failures.count == 2)
        #expect(s.stub.operations.isEmpty)
    }

    @Test func aRefusalIsReportedAndNothingIsRecorded() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx)
        s.stub.refuse = true
        try fx.file("/private/var/log/system.log")
        let logs = try lockedFolder(fx, "/private/var/log")
        defer { chmod(logs.path, 0o755) }
        let outcome = s.service.moveToTrash([TrashRequest(url: logs.appendingPathComponent("system.log"), allowedRoot: logs)],
                                            module: .cleanup)
        #expect(outcome.moved.isEmpty)
        #expect(outcome.failures.first?.reason == "Stub says no.")
        #expect(s.service.ledger.all.isEmpty)
    }

    @Test func undoWithTheHelperOffExplainsAndKeepsTheEntry() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx)
        try fx.file("/Library/Caches/com.example/blob")
        let caches = try lockedFolder(fx, "/Library/Caches")
        defer { chmod(caches.path, 0o755) }
        let outcome = s.service.moveToTrash([TrashRequest(url: caches.appendingPathComponent("com.example"), allowedRoot: caches)],
                                            module: .cleanup)
        s.service.helper.use(nil)
        let undo = s.service.undo(batch: outcome.batch)
        #expect(undo.restored.isEmpty)
        #expect(undo.failures.first?.reason.contains("Settings") == true)
        #expect(s.service.ledger.all.count == 1)
        s.service.helper.use(s.stub) // tidy: put it back
        #expect(s.service.undo(batch: outcome.batch).restored.count == 1)
    }

    @Test func launchItemRemovalIsOneHelperStepInTheLedger() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx)
        let plist = try fx.plist("/Library/LaunchDaemons/com.example.updater.plist", ["Label": "com.example.updater"])
        let daemons = try lockedFolder(fx, "/Library/LaunchDaemons")
        defer { chmod(daemons.path, 0o755) }
        let entry = try s.service.moveLaunchItemToTrash(plist: plist, label: "com.example.updater", within: daemons,
                                                        module: .performance, batch: UUID())
        #expect(entry.privileged == true)
        #expect(s.stub.operations == [.bootoutAndTrashLaunchDaemon(label: "com.example.updater", plist: plist.path)])
        #expect(s.service.undo(batch: entry.batch).restored.count == 1)
        #expect(PathUtils.lstatError(plist.path) == 0)

        s.service.helper.use(nil)
        #expect(throws: TrashError.self) {
            try s.service.moveLaunchItemToTrash(plist: plist, label: "com.example.updater", within: daemons,
                                                module: .performance, batch: UUID())
        }
    }

    @Test func ledgersWrittenBeforeTheHelperStillLoad() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let trashed = try fx.file("/somewhere/trashed-item")
        let url = fx.roots.appData.appendingPathComponent("trash-ledger.json")
        let old = """
        [{"allowedRoot":"/x","batch":"\(UUID().uuidString)","bytes":12,"date":"2026-10-01T10:00:00Z",
          "id":"\(UUID().uuidString)","module":"cleanup","original":"/x/item","trashed":"\(trashed.path)"}]
        """
        try fx.file("~/Library/Application Support/Housekeeping/trash-ledger.json", contents: Data(old.utf8))
        let ledger = TrashLedger(fileURL: url)
        #expect(ledger.lastError == nil)
        #expect(ledger.all.count == 1 && ledger.all.first?.privileged == nil)

        let plain = LedgerEntry(id: UUID(), batch: UUID(), date: Date(timeIntervalSince1970: 1_800_000_000), module: .cleanup,
                                original: "/a", trashed: "/b", allowedRoot: "/", bytes: 1)
        var privileged = plain
        privileged.privileged = true
        let plainJSON = String(decoding: try JSONFile.encoder.encode(plain), as: UTF8.self)
        let privilegedJSON = String(decoding: try JSONFile.encoder.encode(privileged), as: UTF8.self)
        #expect(!plainJSON.contains("privileged"))
        #expect(privilegedJSON.contains("\"privileged\" : true"))
        #expect(try JSONFile.decoder.decode(LedgerEntry.self, from: Data(privilegedJSON.utf8)) == privileged)
    }

    // MARK: Admin tasks

    @Test func adminStepsMapOntoTheClosedOperations() {
        var estimates = MaintenanceEstimates()
        estimates.purgeableBytes = 5_000
        estimates.snapshots = ["com.apple.TimeMachine.2026-10-18-120000.local"]
        let steps = { (task: MaintenanceTaskID) in MaintenancePlanner.steps(for: task, estimates: estimates) }
        #expect(steps(.flushDNS).map(HelperOperation.operations) == [[.flushDNS]])
        #expect(steps(.reindexSpotlight).map(HelperOperation.operations) == [[.reindexSpotlight]])
        #expect(steps(.freePurgeable).map(HelperOperation.operations) == [[.thinLocalSnapshots(bytes: 5_000)]])
        #expect(steps(.thinSnapshots).map(HelperOperation.operations)
                == [[.thinLocalSnapshots(bytes: MaintenancePlanner.thinEverything)]])
        #expect(steps(.resetHomePermissions).map(HelperOperation.operations) == [nil])
        let wifi = WiFiScanner.removalStep(device: "en0", ssids: ["Home", "Café"])
        #expect(HelperOperation.operations(for: wifi) == [.removeWiFiNetwork(ssid: "Home"), .removeWiFiNetwork(ssid: "Café")])
        #expect(HelperOperation.operations(for: .user(SystemCommand("/usr/bin/tccutil", ["reset", "All", "com.example"]))) == nil)
        #expect(HelperOperation.operations(for: .admin([SystemCommand("/bin/launchctl", ["bootout", "system/x"])])) == nil)
        // The same argv either way: the confirmation sheet shows exactly what the helper runs.
        #expect(steps(.flushDNS).first?.commands == HelperCommands.flushDNS)
        #expect(steps(.reindexSpotlight).first?.commands == HelperCommands.reindexSpotlight)
        #expect(PackageReceipts.forgetCommand(["com.example.a"]) != nil)
    }

    @Test func systemChangerUsesTheHelperOnlyForItsSteps() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let stub = StubHelper(trash: try fx.dir("/stub-trash"))
        let runner = RecordingCommandRunner()
        let route = HelperRoute(stub)
        let changer = SystemChanger(runner: runner, simulate: false, helper: route)
        let estimates = MaintenanceEstimates()
        let flush = try #require(MaintenancePlanner.steps(for: .flushDNS, estimates: estimates).first)
        let permissions = try #require(MaintenancePlanner.steps(for: .resetHomePermissions, estimates: estimates).first)
        #expect(changer.runsThroughHelper(flush) && !changer.runsThroughHelper(permissions))

        #expect(await changer.perform(flush, confirmed: UserConfirmation()).isSuccess)
        #expect(stub.operations == [.flushDNS] && runner.calls.isEmpty)
        _ = await changer.perform(permissions, confirmed: UserConfirmation())
        #expect(runner.calls.first?.first == AdministratorScript.osascript)
        #expect(stub.operations == [.flushDNS])

        let simulated = SystemChanger(runner: runner, simulate: true, helper: route)
        if case .simulated = await simulated.perform(flush, confirmed: UserConfirmation()) {} else { Issue.record("expected simulated") }
        #expect(stub.operations.count == 1 && runner.calls.count == 1)

        route.use(nil)
        _ = await changer.perform(flush, confirmed: UserConfirmation())
        #expect(runner.calls.count == 2 && runner.calls.last?.first == AdministratorScript.osascript)
        #expect(!changer.runsThroughHelper(flush))
    }

    @Test func forgettingReceiptsUsesTheHelperWhenOn() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let stub = StubHelper(trash: try fx.dir("/stub-trash"))
        let runner = RecordingCommandRunner()
        let route = HelperRoute(stub)
        guard case .success = await PackageReceipts.forget(["com.example.a", "com.example.b"], runner: runner, helper: route) else {
            Issue.record("expected success"); return
        }
        #expect(stub.operations == [.forgetPackageReceipt(id: "com.example.a"), .forgetPackageReceipt(id: "com.example.b")])
        #expect(runner.calls.isEmpty)
        guard case .failure = await PackageReceipts.forget(["bad id"], runner: runner, helper: route) else {
            Issue.record("expected failure"); return
        }
        #expect(stub.operations.count == 2)
        stub.refuse = true
        guard case .failure(let error) = await PackageReceipts.forget(["com.example.c"], runner: runner, helper: route) else {
            Issue.record("expected failure"); return
        }
        #expect(error.description == "Stub says no.")
        route.use(nil)
        _ = await PackageReceipts.forget(["com.example.d"], runner: runner, helper: route)
        #expect(runner.calls.first?.first == AdministratorScript.osascript)
    }

    // MARK: Cleanup

    @Test func systemCachesAndLogsBecomeActionableOnlyWithTheHelper() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/Library/Caches/com.example.shared/blob", bytes: 4_000)
        try fx.file("/Library/Logs/Tool/tool.log", bytes: 2_000)
        try fx.file("/private/var/log/install.log", bytes: 2_000)
        for privileged in [false, true] {
            let result = await CleanupScanner(roots: fx.roots, privileged: privileged).scan()
            for id in ["systemCaches", "systemLogs"] {
                let category = try #require(result.categories.first { $0.id == id })
                #expect(category.info.actionable == privileged)
                #expect(!category.items.isEmpty)
                for item in category.items {
                    #expect(item.canTrash == privileged, "\(id) \(item.title)")
                    #expect(item.risk == .review && !item.selected)
                }
            }
        }
    }

    @Test func systemCacheWithUnreadableSubfolderRoutesToHelper() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx)
        let sub = try fx.dir("/Library/Caches/com.example.system/rootOnly")
        try fx.file("/Library/Caches/com.example.system/rootOnly/secret", bytes: 1_024)
        chmod(sub.path, 0o000)
        defer { chmod(sub.path, 0o755) }
        let caches = try lockedFolder(fx, "/Library/Caches")
        defer { chmod(caches.path, 0o755) }
        let item = caches.appendingPathComponent("com.example.system")

        if access(sub.path, R_OK) != 0 {
            let outcome = s.service.moveToTrash([TrashRequest(url: item, allowedRoot: caches)], module: .cleanup)
            #expect(outcome.failures.isEmpty)
            #expect(outcome.moved.first?.privileged == true)
            #expect(s.stub.operations == [.moveToTrash(path: item.path, allowedRoot: caches.path)])
        }
    }
}
