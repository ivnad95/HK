import Foundation
import Testing
@testable import HousekeepingCore

/// M24b: a cache a tool has open right now is never moved, whether or not the tool has a bundle ID.
@Suite("Open files")
struct OpenFilesTests {
    /// One user's open files as `lsof -F pctn` prints them: a login window on /dev/null and a socket, uv in its cache,
    /// node watching a folder plus a port and a kqueue, ollama with a C-locale escaped name, a second process on a file
    /// uv already holds, brew in a sibling folder whose name shares a prefix, python inside node's folder.
    static func lsof(_ fx: Fixture) -> String {
        let caches = fx.resolve("~/Library/Caches").path
        let app = fx.resolve("~/Developer/app").path
        return """
        p1
        cloginwindow
        f0
        tCHR
        n/dev/null
        f3
        tunix
        n->0x2165a1204c2b4356
        p2
        cuv
        f5
        tREG
        n\(caches)/uv/archive-v0/abc/x.whl
        f6
        tDIR
        n\(caches)/uv
        p3
        cnode
        f20
        tDIR
        n\(app)/node_modules/.cache
        f21
        tIPv4
        n127.0.0.1:5173
        f22
        tKQUEUE
        ncount=0, state=0x8
        p4
        collama
        f7
        tREG
        n\(caches)/ollama/mod\\xc3\\xa8le.bin
        p5
        cGoogle Chrome Helper
        f9
        tREG
        n\(caches)/uv/archive-v0/abc/x.whl
        p6
        cbrew
        f4
        tREG
        n\(caches)/uv-old/y.tar
        p7
        cpython3
        f3
        tREG
        n\(app)/node_modules/.cache/a.json

        """
    }

    func item(_ url: URL) -> ScanItem {
        ScanItem(url: url, allowedRoot: url.deletingLastPathComponent(), allocatedSize: 1, logicalSize: 1,
                 category: "x", risk: .safe, isDirectory: true, canTrash: true)
    }

    @Test func onlyFilesAndFoldersAreKeptWithTheFirstCommandThatHoldsThem() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let caches = fx.resolve("~/Library/Caches").path
        let app = fx.resolve("~/Developer/app").path
        let entries = OpenFileSet(entries: OpenFiles.entries(fromLsof: Self.lsof(fx))).entries
        #expect(entries.map { "\($0.command) \($0.path)" } == [
            "node \(app)/node_modules/.cache",
            "python3 \(app)/node_modules/.cache/a.json",
            "ollama \(caches)/ollama/modèle.bin", // `\xNN` bytes put back and decoded
            "uv \(caches)/uv",
            "brew \(caches)/uv-old/y.tar",
            "uv \(caches)/uv/archive-v0/abc/x.whl", // Chrome's second handle on it doesn't take it over
        ])
    }

    @Test func heldBackWhenSomethingIsOpenAtOrInsideTheItem() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let open = OpenFileSet(entries: OpenFiles.entries(fromLsof: Self.lsof(fx)))
        let uv = fx.resolve("~/Library/Caches/uv")
        let held = OpenFiles.heldBack([
            item(uv), // open itself, and a file inside
            item(fx.resolve("~/Library/Caches/ollama")), // a file inside
            item(fx.resolve("~/Developer/app/node_modules")), // node's folder inside; node named, not python
            item(fx.resolve("~/Library/Caches/uv-old")), // brew's file inside
            item(fx.resolve("~/Developer/app/node_modules/.cache/b.json")), // inside an open folder: not held
            item(fx.resolve("~/Library/Caches/uv2")), // shares a prefix with uv only
            item(URL(fileURLWithPath: uv.path.uppercased())), // case-insensitive disks
        ], open: open)
        #expect(held.map(\.item.url.lastPathComponent) == ["uv", "ollama", "node_modules", "uv-old", "UV"])
        #expect(held.map { String($0.reason.prefix { $0 != " " }) } == ["uv", "ollama", "node", "brew", "uv"])
        #expect(held.first?.reason == "uv has it open, so this was left in place. Quit it and try again.")
        #expect(OpenFiles.heldBack([item(uv)], open: OpenFileSet()).isEmpty)
    }

    @Test func aSiblingWhoseNameSharesThePrefixDoesNotHideWhatIsInside() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let caches = fx.resolve("~/Library/Caches").path
        // "uv-old/…" sorts between "uv" and "uv/…" ("-" < "/"), so the folder's own block starts after the sibling.
        let open = OpenFileSet(entries: [.init(path: "\(caches)/uv-old/y.tar", command: "brew"),
                                         .init(path: "\(caches)/uv/archive/x.whl", command: "uv")])
        #expect(open.command(holding: "\(caches)/uv") == "uv")
        #expect(open.command(holding: "\(caches)/uv-old") == "brew")
        #expect(open.command(holding: "\(caches)/u") == nil)
        #expect(open.command(holding: caches) == "brew") // the first open path inside, in path order: uv-old before uv/
    }

    @Test func snapshotAsksLsofForThisUsersOpenFilesWithoutWorkingDirectoriesOrImages() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let output = Self.lsof(fx)
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 0, stdout: output, stderr: "") }
        let open = await OpenFiles.snapshot(runner: runner)
        let call = try #require(runner.calls.first)
        #expect(call[0] == "/usr/sbin/lsof")
        #expect(call.contains("-a"), "selections are ORed without -a, so the exclusion would not apply")
        let exclusion = try #require(call.firstIndex(of: "-d"))
        #expect(call[exclusion + 1] == "^cwd,^txt,^mem,^rtd")
        #expect(call.contains("-u") && call.contains("-w") && call.contains("-n") && call.contains("-P"))
        let fields = try #require(call.firstIndex(of: "-F"))
        #expect(call[fields + 1] == "pctn")
        #expect(open.entries.count == 6)
    }

    @Test func aFailingLsofHoldsNothingBack() async throws {
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "lsof: no") }
        let open = await OpenFiles.snapshot(runner: runner)
        #expect(open.isEmpty)
    }

    @Test func aSlowLsofIsGivenUpAfterTheTimeout() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        // As in WorkInProgressTests: the late answer holds real entries, so an empty set proves the deadline won.
        let open = await OpenFiles.snapshot(runner: SlowRunner(output: Self.lsof(fx)), timeout: .milliseconds(200))
        #expect(open.isEmpty)
        try await Task.sleep(for: .seconds(1)) // the late finish lands while the test is alive; no second resume
    }

    @Test func inUseHoldsBackOwnersThenWorkThenOpenFilesWithoutRepeating() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = fx.resolve("~/Developer/app")
        var owned = item(fx.resolve("~/Library/Caches/com.example"))
        owned.ownerBundleID = "com.example"
        owned.ownerName = "Example"
        owned.quitOwnerFirst = true
        let modules = item(app.appendingPathComponent("node_modules"))
        let uv = item(fx.resolve("~/Library/Caches/uv"))
        let idle = item(fx.resolve("~/Library/Caches/idle"))
        let work = WorkSignals(workplaces: [.init(path: app.path, reason: "A terminal is open in it")])
        let open = OpenFileSet(entries: [.init(path: owned.url.path + "/a.db", command: "Example"),
                                         .init(path: modules.url.path + "/.cache/x", command: "node"),
                                         .init(path: uv.url.path + "/x.whl", command: "uv")])
        let held = InUse.heldBack([owned, modules, uv, idle], openApps: ["COM.EXAMPLE"], work: work, open: open)
        #expect(held.map(\.item.url.lastPathComponent) == ["com.example", "node_modules", "uv"])
        #expect(held.map(\.reason) == [
            OpenOwners.heldBackReason("Example"),
            WorkInProgress.heldBackReason("A terminal is open in it"),
            OpenFiles.heldBackReason("uv"),
        ])
        #expect(InUse.heldBack([owned, modules, uv, idle], openApps: [], work: WorkSignals(), open: OpenFileSet()).isEmpty)
    }

    @Test func theMenuBarCleanLeavesAnOpenCacheInPlaceAndSaysWhy() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let history = HistoryStore(roots: fx.roots)
        let stub = StubCompanionTrash()
        var clean = QuickClean()
        clean.startScan()
        clean.finishScan(CompanionCleanTests.result())
        clean.requestConfirmation()
        let confirmedValue = clean.confirm()
        let confirmed = try #require(confirmedValue)
        let open = OpenFileSet(entries: [.init(path: "/fx/caches/big-cache/index.db", command: "ollama")])
        let outcome = QuickCleanAction.perform(confirmed, trash: stub, history: history, open: open)
        let call = try #require(stub.moveCalls.first)
        #expect(Set(call.requests.map(\.url.lastPathComponent)) == ["small-cache", "app-log"])
        #expect(outcome.failures.map(\.path) == ["/fx/caches/big-cache"])
        #expect(outcome.failures.first?.reason == "ollama has it open, so this was left in place. Quit it and try again.")
    }
}

/// A runner whose `lsof` comes back too late, with real entries in its answer.
private struct SlowRunner: CommandRunning {
    let output: String
    func run(_ executable: String, _ arguments: [String]) async throws(CommandError) -> CommandResult {
        try? await Task.sleep(for: .milliseconds(600))
        return CommandResult(status: 0, stdout: output, stderr: "")
    }
}

extension OpenFilesTests {
    /// M24b review: a read that didn't finish is not "nothing open"; the owner-sensitive items stay in place.
    @Test func anUncheckedSetHoldsBackOnlyOwnerSensitiveItems() throws {
        let fx = try Fixture(); defer { fx.remove() }
        func item(_ path: String, quitOwnerFirst: Bool) -> ScanItem {
            var item = ScanItem(url: fx.resolve(path), allowedRoot: fx.resolve("~/Library"), allocatedSize: 1, logicalSize: 1,
                                category: "x", risk: .safe, isDirectory: true, canTrash: true)
            item.quitOwnerFirst = quitOwnerFirst
            return item
        }
        let unchecked = OpenFileSet(entries: [], checked: false)
        let held = OpenFiles.heldBack([item("~/Library/Caches/uv", quitOwnerFirst: true),
                                       item("~/Developer/app/node_modules", quitOwnerFirst: false)], open: unchecked)
        #expect(held.map(\.item.url.path) == [fx.resolve("~/Library/Caches/uv").path])
        #expect(held.first?.reason == OpenFiles.uncheckedReason)
        #expect(OpenFiles.heldBack([item("~/Library/Caches/uv", quitOwnerFirst: true)], open: OpenFileSet()).isEmpty)
    }

    @Test func aFailingLsofLeavesAnUncheckedSet() async {
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "no") }
        let set = await OpenFiles.snapshot(runner: runner)
        #expect(!set.checked && set.isEmpty)
    }
}
