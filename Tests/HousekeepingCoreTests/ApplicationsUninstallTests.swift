import Foundation
import Testing
@testable import HousekeepingCore

/// These move fixture files into the user's Trash (that's what `trashItem` does) and always
/// put them back with Undo, so the real Trash is left as it was.
@Suite("ApplicationsUninstall", .serialized)
struct ApplicationsUninstallTests {
    func service(_ fx: Fixture) -> TrashService {
        TrashService(pathGuard: PathGuardTests.makeGuard(fx),
                     ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")))
    }

    @Test func planTrashUndoRoundTrip() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try ApplicationsComponentTests.populate(fx)
        let app = fx.appRecord("/Applications/Notes.app")
        let components = await ApplicationsComponentTests.finder(fx).components(for: app)
        let selection = UninstallPlan.recommendedSelection(components)
        let plan = try #require(UninstallPlan(app: app, components: components, selected: selection))

        // Recommended = certain, movable matches. Name matches, shared group data, root-owned
        // items and the Dock tile stay out unless the user picks them.
        let planned = Set(plan.components.map { $0.url!.path })
        #expect(planned.contains(fx.resolve("~/Library/Caches/com.example.notes").path))
        #expect(planned.contains(fx.resolve("~/Library/Preferences/com.example.notes.plist").path))
        #expect(!planned.contains(fx.resolve("~/Library/Application Support/Notes").path))
        #expect(!planned.contains(fx.resolve("~/Library/Group Containers/group.com.example.notes").path))
        #expect(!planned.contains(fx.resolve("/Library/LaunchDaemons/com.example.notes.helper.plist").path))
        #expect(plan.requests.first?.url == app.url && plan.requests.first?.allowedRoot == app.allowedRoot)
        #expect(plan.requests.dropFirst().allSatisfy { PathUtils.isStrictlyInside($0.url.path, $0.allowedRoot.path) })

        let before = try CleanupScannerTests().snapshot(fx.root)
        let trash = service(fx)
        let outcome = trash.uninstall([plan])
        #expect(outcome.trash.failures.isEmpty)
        #expect(outcome.trash.moved.count == plan.itemCount)
        #expect(outcome.removedApps.map(\.name) == ["Notes"])
        #expect(!FileManager.default.fileExists(atPath: app.url.path))
        #expect(!FileManager.default.fileExists(atPath: fx.resolve("~/Library/Caches/com.example.notes").path))
        #expect(FileManager.default.fileExists(atPath: fx.resolve("~/Library/Application Support/Notes").path))
        #expect(outcome.trash.moved.allSatisfy { $0.module == .applications })

        let undo = trash.undo(batch: outcome.trash.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == plan.itemCount)
        let ledgerFolder = fx.roots.appData.path
        let after = try CleanupScannerTests().snapshot(fx.root).filter { !$0.key.hasPrefix(ledgerFolder) }
        #expect(after.keys.sorted() == before.keys.sorted()) // everything is back (only the ledger is new)
        #expect(trash.ledger.all.isEmpty)
    }

    @Test func receiptsAreCollectedNotMoved() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = try fx.appBundle("/Applications/Notes.app", bundleID: "com.example.notes")
        let app = fx.appRecord("/Applications/Notes.app")
        let receipt = AppComponent(kind: .receipts, url: nil, allowedRoot: nil, title: "com.example.notes.pkg",
                                   match: .receipt, canTrash: false, risk: .review, packageID: "com.example.notes.pkg")
        let bundle = AppComponent(kind: .binaries, url: url, allowedRoot: app.allowedRoot, title: "Notes.app",
                                  match: .bundle, canTrash: true, risk: .safe)
        let plan = try #require(UninstallPlan(app: app, components: [bundle, receipt], selected: [bundle.id, receipt.id]))
        #expect(plan.requests.count == 1)
        #expect(plan.receipts == ["com.example.notes.pkg"])
        #expect(!UninstallPlan.recommendedSelection([receipt]).contains(receipt.id))
    }

    @Test func lockedAppsHaveNoPlan() {
        let app = AppRecord(url: URL(fileURLWithPath: "/Applications/Housekeeper.app"),
                            allowedRoot: URL(fileURLWithPath: "/Applications"), name: "Housekeeper",
                            bundleID: "app.housekeeping.mac", lockReason: "This is HouseKeeper")
        #expect(UninstallPlan(app: app, components: [], selected: []) == nil)
    }

    @Test func appThatCantBeMovedReportsFailure() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Locked.app", bundleID: "com.example.locked")
        let prefs = try fx.file("~/Library/Preferences/com.example.locked.plist")
        let app = fx.appRecord("/Applications/Locked.app")
        let applications = fx.resolve("/Applications")
        chmod(applications.path, 0o555) // like a root-owned folder: no escalation, just a failure
        defer { chmod(applications.path, 0o755) }
        let pref = AppComponent(kind: .preferences, url: prefs, allowedRoot: fx.resolve("~/Library/Preferences"),
                                title: prefs.lastPathComponent, match: .bundleID, canTrash: true, risk: .safe)
        let plan = try #require(UninstallPlan(app: app, components: [pref], selected: [pref.id]))
        let outcome = service(fx).uninstall([plan])
        #expect(outcome.trash.moved.isEmpty && outcome.trash.failures.count == 2)
        #expect(outcome.trash.failures.last?.reason.contains("Left in place") == true)
        #expect(outcome.removedApps.isEmpty)
        #expect(FileManager.default.fileExists(atPath: app.url.path))
        #expect(FileManager.default.fileExists(atPath: prefs.path)) // the app stays installed with its settings
    }

    @Test func escapingComponentIsRefused() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Notes.app", bundleID: "com.example.notes")
        try fx.file("/outside/precious.txt")
        let caches = try fx.dir("~/Library/Caches")
        let link = try fx.symlink("~/Library/Caches/com.example.notes", to: fx.resolve("/outside").path)
        let app = fx.appRecord("/Applications/Notes.app")
        // Even if a caller marks it movable, the path guard stops it at the Trash service.
        let forged = AppComponent(kind: .caches, url: link, allowedRoot: caches, title: "com.example.notes",
                                  match: .bundleID, canTrash: true, risk: .safe)
        let plan = try #require(UninstallPlan(app: app, components: [forged], selected: [forged.id]))
        let trash = service(fx)
        let outcome = trash.uninstall([plan])
        #expect(outcome.trash.failures.map(\.path) == [link.path])
        #expect(FileManager.default.fileExists(atPath: fx.resolve("/outside/precious.txt").path))
        _ = trash.undo(batch: outcome.trash.batch) // puts the bundle back
        #expect(FileManager.default.fileExists(atPath: app.url.path))
    }

    @Test func forgetReceiptsGoesThroughTheRunnerAsAdmin() async {
        let runner = RecordingCommandRunner()
        let result = await PackageReceipts.forget(["com.example.notes.pkg", "com.example.helper"], runner: runner)
        #expect((try? result.get()) != nil)
        #expect(runner.calls == [["/usr/bin/osascript", "-e",
            "do shell script \"/usr/sbin/pkgutil --forget com.example.notes.pkg && /usr/sbin/pkgutil --forget com.example.helper\" with administrator privileges"]])

        // IDs that could smuggle in shell or AppleScript syntax never reach the runner.
        let refused = RecordingCommandRunner()
        for bad in ["com.x\"; rm -rf ~", "com.x && echo", "", "-rf", "com.x\\\" "] {
            let outcome = await PackageReceipts.forget([bad], runner: refused)
            #expect((try? outcome.get()) == nil)
        }
        #expect(refused.calls.isEmpty)

        let failing = RecordingCommandRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "User canceled.") }
        let cancelled = await PackageReceipts.forget(["com.example.notes.pkg"], runner: failing)
        #expect((try? cancelled.get()) == nil)
    }
}

@Suite("ApplicationsTrashWatcher")
struct ApplicationsTrashWatcherTests {
    final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        func add(_ new: [URL]) { lock.withLock { urls += new } }
        var all: [URL] { lock.withLock { urls } }
    }

    @Test func reportsNewAppsOnly() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let trash = try fx.dir("~/.Trash")
        try fx.dir("~/.Trash/Already.app")
        let reports = Reports()
        let watcher = TrashWatcher(folder: trash, debounce: .milliseconds(50)) { reports.add($0) }
        #expect(watcher.start() == .watching)
        defer { watcher.stop() }
        try fx.file("~/.Trash/notes.txt")
        try fx.dir("~/.Trash/Inkwell.app/Contents")
        for _ in 0..<60 where reports.all.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(reports.all.map(\.lastPathComponent) == ["Inkwell.app"])
    }

    @Test func permissionDeniedWatcherCanBeRetriedAfterAccessIsRestored() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let trash = try fx.dir("~/.Trash")
        try fx.dir("~/.Trash/Already.app")
        fx.lock(trash)
        let reports = Reports()
        let watcher = TrashWatcher(folder: trash) { reports.add($0) }
        #expect(watcher.start() == .needsPermission)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: trash.path)
        #expect(watcher.start() == .watching)
        defer { watcher.stop() }
        #expect(reports.all.isEmpty)
    }

    @Test func missingOrUnreadableTrash() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let missing = TrashWatcher(folder: fx.resolve("~/.Trash")) { _ in }
        if case .unavailable = missing.start() {} else { Issue.record("expected unavailable") }
        let trash = try fx.dir("~/.Trash")
        fx.lock(trash)
        #expect(TrashWatcher(folder: trash) { _ in }.start() == .needsPermission)
    }
}
