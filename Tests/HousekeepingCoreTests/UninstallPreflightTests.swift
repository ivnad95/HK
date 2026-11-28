import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// The uninstaller's pre-flight (how each item would leave, decided before anything moves) and the item-by-item run
/// with Stop. Root-owned apps are stood in for by a read-only `/Applications` in the fixture; the helper is a stub that
/// moves into a fixture Trash, so on the helper path the real Trash is never involved.
@Suite("UninstallPreflight", .serialized)
struct UninstallPreflightTests {
    /// The routing stub from the helper tests, with a status answer we choose.
    final class Helper: PrivilegedHelping, @unchecked Sendable {
        let stub: HelperTrashRoutingTests.StubHelper
        let state: HelperHealth
        private let lock = NSLock()
        private var asked = 0

        init(_ stub: HelperTrashRoutingTests.StubHelper, health: HelperHealth) {
            self.stub = stub
            state = health
        }

        var statusChecks: Int { lock.withLock { asked } }
        func perform(_ request: HelperRequest) -> HelperReply { stub.perform(request) }
        func health() -> HelperHealth {
            lock.withLock { asked += 1 }
            return state
        }
    }

    static let connected = HelperHealth.connected(HelperStatusInfo(
        protocolVersion: HelperConstants.protocolVersion, build: nil, appPath: nil, accepted: true, uid: getuid()))
    static let down = HelperHealth.notResponding(HelperCallFailure.timedOut(5).message)

    struct Setup {
        let fx: Fixture
        let trash: TrashService
        let helper: Helper?
        let stub: HelperTrashRoutingTests.StubHelper

        /// `health` nil: the helper is off (no route).
        init(_ fx: Fixture, health: HelperHealth?) throws {
            self.fx = fx
            let stub = HelperTrashRoutingTests.StubHelper(trash: try fx.dir("/stub-trash"))
            let helper = health.map { Helper(stub, health: $0) }
            self.stub = stub
            self.helper = helper
            trash = TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                                 ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")),
                                 helper: HelperRoute(helper))
        }

        /// A root-owned app: its folder is read-only for this account (unlocked again in `unlock()`).
        func systemApp(_ name: String) throws -> UninstallPlan {
            unlock()
            try fx.appBundle("/Applications/\(name).app", bundleID: "com.example.\(name.lowercased())")
            chmod(fx.path("/Applications"), 0o555)
            return try #require(UninstallPlan(app: fx.appRecord("/Applications/\(name).app"), components: [], selected: []))
        }

        /// An app this account owns, in ~/Applications, with one cache folder.
        func userApp(_ name: String) throws -> UninstallPlan {
            try fx.appBundle("~/Applications/\(name).app", bundleID: "com.example.\(name.lowercased())")
            let cache = try fx.file("~/Library/Caches/com.example.\(name.lowercased())/blob")
                .deletingLastPathComponent()
            let component = AppComponent(kind: .caches, url: cache, allowedRoot: fx.resolve("~/Library/Caches"),
                                         title: cache.lastPathComponent, match: .bundleID, canTrash: true, risk: .safe)
            return try #require(UninstallPlan(app: fx.appRecord("~/Applications/\(name).app"), components: [component],
                                              selected: [component.id]))
        }

        func unlock() { chmod(fx.path("/Applications"), 0o755) }
    }

    // MARK: Classification

    @Test func rootOwnedAppsWithoutTheHelperNeedItBeforeAnythingStarts() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx, health: nil)
        defer { s.unlock() } // before fx.remove(), even if setup throws while /Applications is read-only
        try fx.dir("/Applications")
        let mail = try s.systemApp("Mailer")
        let notes = try s.userApp("Notes")

        let check = UninstallPreflight.check([mail, notes], trash: s.trash)
        #expect(check.helper == .unavailable(UninstallPreflight.helperOff))
        #expect(check.waitingForHelper.map(\.plan.app.name) == ["Mailer"])
        #expect(check.startable.map(\.plan.app.name) == ["Notes"])
        let notesCheck = try #require(check.apps.last)
        #expect(notesCheck.items.allSatisfy { $0.route == .direct })
        #expect(check.movableItemCount == 2) // Notes and its cache
        #expect(check.totalItems == 3)
        #expect(s.stub.operations.isEmpty)
    }

    @Test func aHelperThatIsDownIsAskedOnceAndNothingIsSent() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx, health: Self.down)
        defer { s.unlock() } // before fx.remove(), even if setup throws while /Applications is read-only
        try fx.dir("/Applications")
        let mail = try s.systemApp("Mailer")

        let check = UninstallPreflight.check([mail], trash: s.trash)
        #expect(check.helper == .unavailable(Self.down.message))
        #expect(check.apps[0].bundle.route == .needsHelper)
        #expect(check.startable.isEmpty)
        #expect(s.helper?.statusChecks == 1)

        // Running it anyway skips the app without trying, and leaves nothing in the ledger.
        let report = s.trash.uninstall(check)
        #expect(report.moved.isEmpty && report.failed.isEmpty)
        #expect(report.skipped.map(\.path) == [mail.app.url.path])
        #expect(report.skipped[0].reason.contains("helper"))
        #expect(s.stub.operations.isEmpty)
        #expect(s.trash.ledger.all.isEmpty)
        #expect(FileManager.default.fileExists(atPath: mail.app.url.path))
    }

    @Test func aConnectedHelperTakesTheRootOwnedApps() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx, health: Self.connected)
        defer { s.unlock() } // before fx.remove(), even if setup throws while /Applications is read-only
        try fx.dir("/Applications")
        let mail = try s.systemApp("Mailer")

        let check = UninstallPreflight.check([mail], trash: s.trash)
        #expect(check.helper == .ready)
        #expect(check.apps[0].bundle.route == .helper)
        let report = s.trash.uninstall(check)
        #expect(report.moved.count == 1 && report.skipped.isEmpty && report.failed.isEmpty)
        #expect(report.outcome.removedApps.map(\.name) == ["Mailer"])
        #expect(s.trash.ledger.all.first?.privileged == true)

        let undo = s.trash.undo(batch: report.outcome.trash.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == 1)
        #expect(FileManager.default.fileExists(atPath: mail.app.url.path))
    }

    @Test func userOwnedItemsNeverAskTheHelper() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx, health: Self.down)
        defer { s.unlock() } // before fx.remove(), even if setup throws while /Applications is read-only
        let notes = try s.userApp("Notes")
        let check = UninstallPreflight.check([notes], trash: s.trash)
        #expect(check.helper == .notNeeded)
        #expect(s.helper?.statusChecks == 0)
        #expect(check.apps[0].items.allSatisfy { $0.route == .direct })
    }

    @Test func blockedItemsAreShownAndSkipped() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx, health: nil)
        defer { s.unlock() } // before fx.remove(), even if setup throws while /Applications is read-only
        let notes = try s.userApp("Notes")
        let gone = try s.userApp("Gone")
        try FileManager.default.removeItem(at: gone.app.url) // removed after the list was read
        // A component whose link leads out of its folder.
        try fx.file("/Library/Preferences/elsewhere.plist")
        let link = try fx.symlink("~/Library/Caches/com.example.link", to: fx.path("/Library/Preferences/elsewhere.plist"))
        let escaping = AppComponent(kind: .caches, url: link, allowedRoot: fx.resolve("~/Library/Caches"), title: "link",
                                    match: .bundleID, canTrash: true, risk: .safe)
        let notesPlus = try #require(UninstallPlan(app: notes.app, components: notes.components + [escaping],
                                                   selected: Set((notes.components + [escaping]).map(\.id))))

        let check = UninstallPreflight.check([notesPlus, gone], trash: s.trash)
        #expect(check.blocked.map(\.plan.app.name) == ["Gone"])
        #expect(check.blocked[0].blockedReason?.contains("Not found") == true)
        let linkItem = try #require(check.apps[0].files.first { $0.request.url == link })
        if case .blocked = linkItem.route {} else { Issue.record("a symlink escape is blocked: \(linkItem.route)") }
        #expect(check.helper == .notNeeded)
    }

    // MARK: Stop

    /// Stop clicked while the second item is moving: it finishes, the rest is skipped, the ledger holds exactly what
    /// moved (one batch), and Undo puts exactly that back.
    @Test func stoppingMidBatchKeepsTheLedgerConsistent() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx, health: Self.connected)
        defer { s.unlock() } // before fx.remove(), even if setup throws while /Applications is read-only
        try fx.dir("/Applications")
        let plans = try ["Alpha", "Bravo", "Charlie", "Delta"].map { try s.systemApp($0) }
        let check = UninstallPreflight.check(plans, trash: s.trash)
        #expect(check.startable.count == 4)

        let stop = UninstallStop()
        let events = EventLog()
        let report = s.trash.uninstall(check, stop: stop) { event in
            events.add(event)
            if case .starting(let index, _, _, _) = event, index == 1 { stop.stop() }
        }
        #expect(report.wasStopped)
        #expect(report.moved.map(\.appName) == ["Alpha", "Bravo"])
        #expect(report.skipped.count == 2 && report.skipped.allSatisfy { $0.reason == TrashService.stoppedReason })
        #expect(report.failed.isEmpty)
        #expect(report.items.map(\.id) == [0, 1, 2, 3])
        #expect(events.finished == 4 && events.started == 2)

        let ledger = s.trash.ledger.all
        #expect(ledger.count == 2)
        #expect(Set(ledger.map(\.batch)) == [report.outcome.trash.batch])
        #expect(Set(ledger.map(\.original)) == Set(report.moved.map(\.path)))
        #expect(TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")).all.count == 2) // persisted
        for name in ["Charlie", "Delta"] { #expect(FileManager.default.fileExists(atPath: fx.path("/Applications/\(name).app"))) }

        let undo = s.trash.undo(batch: report.outcome.trash.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == 2)
        #expect(s.trash.ledger.all.isEmpty)
        for name in ["Alpha", "Bravo"] { #expect(FileManager.default.fileExists(atPath: fx.path("/Applications/\(name).app"))) }
    }

    @Test func stoppingBeforeTheFirstItemMovesNothing() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx, health: Self.connected)
        defer { s.unlock() } // before fx.remove(), even if setup throws while /Applications is read-only
        try fx.dir("/Applications")
        let plan = try s.systemApp("Alpha")
        let stop = UninstallStop()
        stop.stop()
        let report = s.trash.uninstall(UninstallPreflight.check([plan], trash: s.trash), stop: stop)
        #expect(report.wasStopped && report.moved.isEmpty && report.skipped.count == 1)
        #expect(s.trash.ledger.all.isEmpty && s.stub.operations.isEmpty)
    }

    /// Mixed: a user-owned app (moved as this account: into the real Trash, put back by Undo, like the other uninstall
    /// tests) and a root-owned one waiting for the helper. Files of an app that stays are left in place.
    @Test func filesStayWithAnAppThatStays() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx, health: nil)
        defer { s.unlock() } // before fx.remove(), even if setup throws while /Applications is read-only
        try fx.dir("/Applications")
        let mail = try s.systemApp("Mailer")
        let cache = try fx.file("~/Library/Caches/com.example.mailer/blob").deletingLastPathComponent()
        let component = AppComponent(kind: .caches, url: cache, allowedRoot: fx.resolve("~/Library/Caches"),
                                     title: "cache", match: .bundleID, canTrash: true, risk: .safe)
        let mailWithCache = try #require(UninstallPlan(app: mail.app, components: [component], selected: [component.id]))
        let notes = try s.userApp("Notes")

        let check = UninstallPreflight.check([mailWithCache, notes], trash: s.trash)
        let report = s.trash.uninstall(check)
        #expect(Set(report.moved.map(\.appName)) == ["Notes"] && report.moved.count == 2)
        #expect(report.skipped.count == 2) // Mailer (needs the helper) and its cache (left with it)
        #expect(report.skipped.contains { $0.path == cache.path && $0.reason.contains("Mailer itself") })
        #expect(FileManager.default.fileExists(atPath: cache.path))
        #expect(report.outcome.removedApps.map(\.name) == ["Notes"])

        let undo = s.trash.undo(batch: report.outcome.trash.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == 2)
        #expect(s.trash.ledger.all.isEmpty)
    }

    final class EventLog: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [UninstallEvent] = []
        func add(_ event: UninstallEvent) { lock.withLock { events.append(event) } }
        var started: Int { lock.withLock { events.filter { if case .starting = $0 { true } else { false } }.count } }
        var finished: Int { lock.withLock { events.filter { if case .finished = $0 { true } else { false } }.count } }
    }
}

extension UninstallPreflightTests {
    /// The helper stopped answering after the pre-flight (the app then detaches it): its items are skipped with that
    /// reason, never retried as this account.
    @Test func aHelperThatDropsOutMidRunIsNotRetriedAsTheUser() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let s = try Setup(fx, health: Self.connected)
        defer { s.unlock() } // before fx.remove(), even if setup throws while /Applications is read-only
        try fx.dir("/Applications")
        let plans = try ["Alpha", "Bravo"].map { try s.systemApp($0) }
        let check = UninstallPreflight.check(plans, trash: s.trash)
        let route = s.trash.helper
        let report = s.trash.uninstall(check) { event in
            if case .finished(let result) = event, result.id == 0 { route.use(nil) }
        }
        #expect(report.moved.map(\.appName) == ["Alpha"])
        #expect(report.skipped.map(\.path) == [plans[1].app.url.path])
        #expect(report.skipped[0].reason.contains("stopped answering"))
        #expect(report.failed.isEmpty)
        let undo = s.trash.undo(batch: report.outcome.trash.batch)
        #expect(undo.restored.isEmpty && undo.failures.count == 1) // Undo needs the helper too, and says so
        #expect(undo.failures[0].reason.contains("Settings"))
        route.use(s.helper)
        #expect(s.trash.undo(batch: report.outcome.trash.batch).restored.count == 1)
        #expect(s.trash.ledger.all.isEmpty)
    }
}
