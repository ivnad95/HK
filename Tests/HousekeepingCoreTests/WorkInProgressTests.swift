import Foundation
import Testing
@testable import HousekeepingCore

/// M24: nothing of a project the user is working on right now is ticked or moved.
@Suite("Work in progress")
struct WorkInProgressTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func lsof(_ fx: Fixture) -> String {
        let home = fx.home.path
        return """
        p1
        cloginwindow
        fcwd
        n/
        p2
        czsh
        fcwd
        n\(home)
        p3
        czsh
        fcwd
        n\(home)/Developer
        p4
        czsh
        fcwd
        n\(home)/Developer/app
        p5
        cnode
        fcwd
        n\(home)/Developer/app
        p6
        cnode
        fcwd
        n\(home)/Documents/ChatGPT/pwa
        p7
        cQuickLookUIService
        fcwd
        n\(home)/Library/Containers/com.apple.quicklook/Data
        p8
        czsh
        fcwd
        n\(fx.root.path)/Volumes/Work/proj
        p9
        czsh
        fcwd
        n\(fx.root.path)/private/tmp
        p10
        cCursor Helper (Plugin)
        fcwd
        n\(home)/Developer/cursor-app
        p11
        czsh
        fcwd
        n\(home)/Developer/gone (deleted)

        """
    }

    @Test func workingDirectoriesBecomeWorkplacesOnlyWherePeopleWork() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let places = WorkInProgress.workplaces(fromLsof: Self.lsof(fx), roots: fx.roots)
        let byPath = Dictionary(uniqueKeysWithValues: places.map { ($0.path, $0.reason) })
        #expect(byPath[fx.resolve("~/Developer/app").path] == "A terminal is open in it") // first command wins
        #expect(byPath[fx.resolve("~/Documents/ChatGPT/pwa").path] == "node is running in it")
        #expect(byPath[fx.resolve("/Volumes/Work/proj").path] == "A terminal is open in it")
        #expect(byPath[fx.resolve("~/Developer/cursor-app").path] == "Open in Cursor")
        #expect(places.count == 4, "\(places)") // not /, home, ~/Developer, ~/Library, /private/tmp, a deleted folder
    }

    @Test func editorWorkspacesOpenedRecentlyCount() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("~/Developer/app")
        try fx.dir("~/Developer/old")
        try fx.dir("~/Developer/multi")
        func storage(_ app: String, _ id: String, _ json: String, daysAgo: Double) throws {
            let folder = fx.resolve("~/Library/Application Support/\(app)/User/workspaceStorage/\(id)")
            try fx.file("~/Library/Application Support/\(app)/User/workspaceStorage/\(id)/workspace.json",
                        contents: Data(json.utf8))
            let date = Self.now.addingTimeInterval(-daysAgo * 86_400)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.path)
        }
        let app = fx.resolve("~/Developer/app").path
        try storage("Cursor", "a1", #"{"folder":"file://\#(app)"}"#, daysAgo: 0.2)
        try storage("Code", "b2", #"{"folder":"file://\#(fx.resolve("~/Developer/old").path)"}"#, daysAgo: 9)
        try storage("Windsurf", "c3", #"{"workspace":"file://\#(fx.resolve("~/Developer/multi/all.code-workspace").path)"}"#,
                    daysAgo: 1.5)
        let places = WorkInProgress.editorWorkplaces(roots: fx.roots, now: Self.now)
        let byPath = Dictionary(uniqueKeysWithValues: places.map { ($0.path, $0.reason) })
        #expect(byPath[app] == "Opened in Cursor today")
        #expect(byPath[fx.resolve("~/Developer/multi").path] == "Opened in Windsurf yesterday")
        #expect(byPath[fx.resolve("~/Developer/old").path] == nil)
        #expect(places.count == 2)
    }

    @Test func xcodeProjectsOpenedRecentlyCount() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("~/Developer/app/App.xcodeproj")
        try fx.dir("~/Developer/pkg")
        func derived(_ name: String, workspace: String, daysAgo: Double) throws {
            let plist: [String: Any] = ["WorkspacePath": workspace,
                                        "LastAccessedDate": Self.now.addingTimeInterval(-daysAgo * 86_400)]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try fx.file("~/Library/Developer/Xcode/DerivedData/\(name)/info.plist", contents: data)
        }
        try derived("App-abc", workspace: fx.resolve("~/Developer/app/App.xcodeproj").path, daysAgo: 3)
        try derived("pkg-def", workspace: fx.resolve("~/Developer/pkg").path, daysAgo: 0)
        try derived("Old-ghi", workspace: fx.resolve("~/Developer/old").path, daysAgo: 30)
        let places = WorkInProgress.editorWorkplaces(roots: fx.roots, now: Self.now)
        let byPath = Dictionary(uniqueKeysWithValues: places.map { ($0.path, $0.reason) })
        #expect(byPath[fx.resolve("~/Developer/app").path] == "Opened in Xcode 3 days ago")
        #expect(byPath[fx.resolve("~/Developer/pkg").path] == "Opened in Xcode today")
        #expect(places.count == 2)
    }

    @Test func activityMatchesInsideEqualAndParentPaths() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = fx.resolve("~/Developer/app").path
        let signals = WorkSignals(workplaces: [.init(path: app, reason: "Open in Cursor")])
        #expect(signals.activity(for: app + "/node_modules") == "Open in Cursor")
        #expect(signals.activity(for: app) == "Open in Cursor")
        #expect(signals.activity(for: app.uppercased()) == "Open in Cursor") // case-insensitive disks
        #expect(signals.activity(for: fx.resolve("~/Developer").path) == "Open in Cursor") // holds the workplace
        #expect(signals.activity(for: fx.resolve("~/Developer/app-2").path) == nil)
        #expect(signals.activity(for: fx.resolve("~/Developer/other/node_modules").path) == nil)
        #expect(WorkSignals().activity(for: app) == nil)
    }

    @Test func heldBackItemsExplainThemselves() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = fx.resolve("~/Developer/app")
        let signals = WorkSignals(workplaces: [.init(path: app.path, reason: "A terminal is open in it")])
        func item(_ url: URL, project: String? = nil) -> ScanItem {
            var item = ScanItem(url: url, allowedRoot: url.deletingLastPathComponent(), allocatedSize: 1, logicalSize: 1,
                                category: "x", risk: .safe, isDirectory: true, canTrash: true)
            item.project = project
            return item
        }
        let derived = fx.resolve("~/Library/Developer/Xcode/DerivedData/App-abc")
        let held = WorkInProgress.heldBack([item(app.appendingPathComponent("node_modules")),
                                            item(derived, project: app.path),
                                            item(fx.resolve("~/Library/Caches/com.example"))], signals: signals)
        #expect(held.map(\.item.url.path) == [app.appendingPathComponent("node_modules").path, derived.path])
        #expect(held.first?.reason == "A terminal is open in it, so this was left in place. Close it and try again.")
        #expect(WorkInProgress.note("Open in Cursor") == "Open in Cursor · not ticked")
    }

    @Test func snapshotAsksLsofForWorkingDirectoriesOnly() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let output = Self.lsof(fx)
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 0, stdout: output, stderr: "") }
        let signals = await WorkInProgress.snapshot(roots: fx.roots, runner: runner, now: Self.now)
        let call = try #require(runner.calls.first)
        #expect(call[0] == "/usr/sbin/lsof")
        #expect(call.contains("cwd") && call.contains("-F") && call.contains("pcn") && call.contains("-n"))
        #expect(signals.workplaces.count == 4)
    }

    @Test func aFailingLsofLeavesNoSignals() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "lsof: no") }
        let signals = await WorkInProgress.snapshot(roots: fx.roots, runner: runner, now: Self.now)
        #expect(signals.isEmpty)
    }

    @Test func cleanupNeverTicksDependenciesOfAProjectBeingWorkedOn() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try CleanupProjectTests.node(fx, "~/Developer/busy-app")
        try CleanupProjectTests.node(fx, "~/Developer/idle-app")
        for path in ["~/Developer/busy-app", "~/Developer/idle-app"] { try CleanupProjectTests.ageTree(fx, path, days: 90) }
        let work = WorkSignals(workplaces: [.init(path: fx.resolve("~/Developer/busy-app").path,
                                                  reason: "A terminal is open in it")])
        let result = await CleanupDeveloperTests.scan(fx, options: CleanupOptions(now: CleanupDeveloperTests.now, work: work))
        let found = try CleanupProjectTests.items(result, CleanupCatalog.projectDependencies)
        let busy = try #require(found[fx.resolve("~/Developer/busy-app/node_modules").path])
        #expect(busy.risk == .review && !busy.selected && busy.detail == "A terminal is open in it · not ticked")
        let idle = try #require(found[fx.resolve("~/Developer/idle-app/node_modules").path])
        #expect(idle.risk == .safe && idle.selected)
    }

    @Test func xcodeBuildDataKnowsItsProject() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let project = fx.resolve("~/Developer/app/App.xcodeproj").path
        try fx.dir("~/Developer/app/App.xcodeproj")
        let plist: [String: Any] = ["WorkspacePath": project, "LastAccessedDate": Date().addingTimeInterval(-60 * 86_400)]
        try fx.file("~/Library/Developer/Xcode/DerivedData/App-abc/info.plist",
                    contents: try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0))
        try fx.file("~/Library/Developer/Xcode/DerivedData/App-abc/Build/x.o", bytes: 9_000)
        try CleanupProjectTests.ageTree(fx, "~/Library/Developer/Xcode/DerivedData/App-abc", days: 60)
        let work = WorkSignals(workplaces: [.init(path: fx.resolve("~/Developer/app").path, reason: "Open in Xcode")])
        let result = await CleanupDeveloperTests.scan(fx, options: CleanupOptions(now: Date(), work: work))
        let found = try CleanupProjectTests.items(result, CleanupCatalog.xcodeBuildData)
        let item = try #require(found[fx.resolve("~/Library/Developer/Xcode/DerivedData/App-abc").path])
        #expect(item.project == project)
        #expect(item.risk == .review && item.detail == "Open in Xcode · not ticked")
    }
}

/// A runner whose `lsof` comes back too late, with real workplaces in its answer.
private struct SlowRunner: CommandRunning {
    let output: String
    func run(_ executable: String, _ arguments: [String]) async throws(CommandError) -> CommandResult {
        try? await Task.sleep(for: .milliseconds(600))
        return CommandResult(status: 0, stdout: output, stderr: "")
    }
}

extension WorkInProgressTests {
    @Test func aSlowLsofIsGivenUpAfterTheTimeout() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        // Both sides sleep on the same clock, so the 200 ms deadline wins even on a loaded machine; the empty result
        // proves it (the runner's answer holds four workplaces). No wall-clock assertion: the parallel suite makes
        // those flaky.
        let signals = await WorkInProgress.snapshot(roots: fx.roots, runner: SlowRunner(output: Self.lsof(fx)),
                                                   now: Self.now, timeout: .milliseconds(200))
        #expect(signals.isEmpty)
        // The late finish lands while the test is still alive: a second resume of the continuation would trap here.
        try await Task.sleep(for: .seconds(1))
    }
}
