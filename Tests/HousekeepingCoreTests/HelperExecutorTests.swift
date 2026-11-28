import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// The live executor, run as the test user against fixture trees: moves go into the fixture's own `~/.Trash`, and every
/// command goes to a `RecordingCommandRunner` (nothing is executed).
@Suite("HelperExecutor", .serialized)
struct HelperExecutorTests {
    struct Harness {
        let fx: Fixture
        let runner: RecordingCommandRunner
        let moves: HelperMoveStore
        let service: HelperService

        init(_ fx: Fixture, runner: RecordingCommandRunner = RecordingCommandRunner()) {
            self.fx = fx
            self.runner = runner
            moves = HelperMoveStore(fileURL: fx.resolve("/helper-state/moves.json"))
            service = HelperService(validator: fx.helperValidator, executor: HelperExecutor(runner: runner, moves: moves))
        }

        func send(_ operation: HelperOperation) async -> HelperReply {
            await service.reply(to: HelperWire.encode(HelperRequest(operation))!, from: fx.requester)
        }
    }

    @Test func moveAndPutBackRoundTrip() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let h = Harness(fx)
        try fx.file("/Library/Caches/com.example.cache/blob", bytes: 50_000)
        try fx.file("~/.Trash/com.example.cache", bytes: 3) // Finder-style collision
        let caches = fx.path("/Library/Caches")

        let moved = await h.send(.moveToTrash(path: "\(caches)/com.example.cache", allowedRoot: caches))
        #expect(moved.status == .ok)
        #expect(moved.trashedPath == fx.path("~/.Trash/com.example.cache 2"))
        #expect(moved.originalPath == "\(caches)/com.example.cache")
        #expect((moved.bytes ?? 0) >= 50_000)
        #expect(PathUtils.lstatError("\(caches)/com.example.cache") == ENOENT)
        #expect(h.moves.all.count == 1)
        let persisted = HelperMoveStore(fileURL: fx.resolve("/helper-state/moves.json")).all
        #expect(persisted.map(\.trashed) == [moved.trashedPath!] && persisted.map(\.inode) == h.moves.all.map(\.inode))

        let back = await h.send(.restore(trashed: moved.trashedPath!, original: moved.originalPath!, allowedRoot: caches))
        #expect(back.status == .ok)
        #expect(try Data(contentsOf: fx.resolve("/Library/Caches/com.example.cache/blob")).count == 50_000)
        #expect(try Data(contentsOf: fx.resolve("~/.Trash/com.example.cache")).count == 3)
        #expect(h.moves.all.isEmpty)
        #expect(h.runner.calls.isEmpty)
    }

    @Test func emptyFoldersMoveToo() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let h = Harness(fx)
        try fx.dir("/Library/Logs/EmptyTool")
        try fx.dir("~/.Trash")
        let logs = fx.path("/Library/Logs")
        let reply = await h.send(.moveToTrash(path: "\(logs)/EmptyTool", allowedRoot: logs))
        #expect(reply.status == .ok && reply.bytes == 0)
        #expect(PathUtils.isDirectory(fx.path("~/.Trash/EmptyTool")))
    }

    @Test func putBackNeedsTheHelpersOwnRecord() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let h = Harness(fx)
        try fx.dir("/Library/LaunchDaemons")
        let planted = try fx.plist("~/.Trash/com.evil.persist.plist", ["Label": "com.evil.persist"])
        let reply = await h.send(.restore(trashed: planted.path, original: fx.path("/Library/LaunchDaemons/com.evil.persist.plist"),
                                          allowedRoot: fx.path("/Library/LaunchDaemons")))
        #expect(reply.status == .refused)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fx.path("/Library/LaunchDaemons")).isEmpty)
        #expect(PathUtils.lstatError(planted.path) == 0)
    }

    @Test func putBackRefusesASwappedItem() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let h = Harness(fx)
        try fx.file("/private/var/log/install.log", bytes: 700)
        try fx.dir("~/.Trash")
        let logs = fx.path("/private/var/log")
        let moved = await h.send(.moveToTrash(path: "\(logs)/install.log", allowedRoot: logs))
        let trashed = try #require(moved.trashedPath)
        // Someone swaps the trashed item for a different file under the same name.
        try FileManager.default.moveItem(atPath: trashed, toPath: fx.path("~/.Trash/original-aside"))
        try fx.file("~/.Trash/install.log", bytes: 5)
        let reply = await h.send(.restore(trashed: trashed, original: "\(logs)/install.log", allowedRoot: logs))
        #expect(reply.status == .failed)
        #expect(PathUtils.lstatError("\(logs)/install.log") == ENOENT)
        #expect(try Data(contentsOf: URL(fileURLWithPath: trashed)).count == 5)
    }

    @Test func trashProblemsLeaveTheItemInPlace() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let h = Harness(fx)
        try fx.file("/Library/Caches/a/blob")
        try fx.file("/Library/Caches/b/blob")
        try fx.file("/Library/Caches/c/blob")
        let caches = fx.path("/Library/Caches")
        // No Trash folder at all.
        #expect(await h.send(.moveToTrash(path: "\(caches)/a", allowedRoot: caches)).status == .failed)
        // A Trash that is a symlink to somewhere else.
        try fx.dir("/decoy")
        try fx.symlink("~/.Trash", to: fx.path("/decoy"))
        #expect(await h.send(.moveToTrash(path: "\(caches)/b", allowedRoot: caches)).status == .failed)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fx.path("/decoy")).isEmpty)
        // A Trash the move isn't permitted into (permission denied is reported, not thrown).
        try FileManager.default.removeItem(atPath: fx.path("~/.Trash"))
        let trash = try fx.dir("~/.Trash")
        chmod(trash.path, 0o555)
        defer { chmod(trash.path, 0o755) }
        let denied = await h.send(.moveToTrash(path: "\(caches)/c", allowedRoot: caches))
        #expect(denied.status == .failed && !denied.message.isEmpty)
        for name in ["a", "b", "c"] { #expect(PathUtils.lstatError("\(caches)/\(name)/blob") == 0) }
        #expect(h.moves.all.isEmpty)
    }

    @Test func bootoutRefusesSwappedPlistLabelInExecutor() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let h = Harness(fx)
        let plist = try fx.plist("/Library/LaunchDaemons/com.example.swap.plist", ["Label": "com.example.other"])
        let plan = HelperMovePlan(location: plist.path, root: fx.path("/Library/LaunchDaemons"), kind: .launchDaemons)
        let reply = await h.service.executor.execute(.bootoutAndTrash(target: "system/com.example.swap", plan: plan),
                                                     for: fx.requester)
        #expect(reply.status == .refused)
        #expect(PathUtils.lstatError(plist.path) == 0)
        #expect(h.runner.calls.isEmpty)
    }

    @Test func moveRecordsPruneWhenTheTrashWasEmptied() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.resolve("/helper-state/moves.json")
        let kept = try fx.file("~/.Trash/kept")
        let records = [HelperMoveRecord(uid: getuid(), trashed: kept.path, original: "/Library/Caches/kept", device: 1, inode: 2, date: Date()),
                       HelperMoveRecord(uid: getuid(), trashed: fx.path("~/.Trash/gone"), original: "/Library/Caches/gone",
                                        device: 1, inode: 3, date: Date())]
        try JSONFile.save(records, to: url)
        #expect(HelperMoveStore(fileURL: url).all.map(\.trashed) == [kept.path])
    }

    @Test func commandsRunAsArgvAndStopAtTheFirstFailure() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let ok = Harness(fx)
        #expect(await ok.send(.flushDNS).status == .ok)
        #expect(ok.runner.calls == [["/usr/bin/dscacheutil", "-flushcache"], ["/usr/bin/killall", "-HUP", "mDNSResponder"]])
        #expect(await ok.send(.purgeMemory).status == .ok)
        #expect(ok.runner.calls.last == ["/usr/sbin/purge"])

        let failing = Harness(fx, runner: RecordingCommandRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "nope") })
        let reply = await failing.send(.flushDNS)
        #expect(reply.status == .failed && reply.message == "nope")
        #expect(failing.runner.calls.count == 1)

        let thin = Harness(fx)
        _ = await thin.send(.thinLocalSnapshots(bytes: 42))
        _ = await thin.send(.forgetPackageReceipt(id: "com.example.tool"))
        _ = await thin.send(.reindexSpotlight)
        #expect(thin.runner.calls == [["/usr/bin/tmutil", "thinlocalsnapshots", "/", "42", "4"],
                                      ["/usr/sbin/pkgutil", "--forget", "com.example.tool"], ["/usr/bin/mdutil", "-E", "/"]])
    }

    @Test func wifiRemovalFindsTheDeviceAndOnlyRemovesSavedNetworks() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let runner = RecordingCommandRunner { _, arguments in
            switch arguments.first {
            case "-listallhardwareports":
                CommandResult(status: 0, stdout: "Hardware Port: Ethernet\nDevice: en1\n\nHardware Port: Wi-Fi\nDevice: en0\n", stderr: "")
            case "-listpreferredwirelessnetworks":
                CommandResult(status: 0, stdout: "Preferred networks on en0:\n\tHome\n\tCafé Wi-Fi\n", stderr: "")
            default:
                CommandResult(status: 0, stdout: "", stderr: "")
            }
        }
        let h = Harness(fx, runner: runner)
        #expect(await h.send(.removeWiFiNetwork(ssid: "Café Wi-Fi")).status == .ok)
        #expect(runner.calls.last == ["/usr/sbin/networksetup", "-removepreferredwirelessnetwork", "en0", "Café Wi-Fi"])
        let before = runner.calls.count
        #expect(await h.send(.removeWiFiNetwork(ssid: "Neighbour")).status == .refused)
        #expect(!runner.calls.dropFirst(before).contains { $0.contains("-removepreferredwirelessnetwork") })
    }

    @Test func launchItemIsBootedOutThenTrashed() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let h = Harness(fx)
        try fx.dir("~/.Trash")
        let plist = try fx.plist("/Library/LaunchDaemons/com.example.updater.plist", ["Label": "com.example.updater"])
        let reply = await h.send(.bootoutAndTrashLaunchDaemon(label: "com.example.updater", plist: plist.path))
        #expect(reply.status == .ok)
        #expect(h.runner.calls == [["/bin/launchctl", "bootout", "system/com.example.updater"]])
        #expect(reply.trashedPath == fx.path("~/.Trash/com.example.updater.plist"))

        // Not loaded: bootout fails, the plist still goes to the Trash.
        let notLoaded = Harness(fx, runner: RecordingCommandRunner { _, _ in CommandResult(status: 3, stdout: "", stderr: "No such process") })
        let agent = try fx.plist("/Library/LaunchAgents/com.example.agent.plist", ["Label": "com.example.agent"])
        let second = await notLoaded.send(.bootoutAndTrashLaunchDaemon(label: "com.example.agent", plist: agent.path))
        #expect(second.status == .ok && second.message.contains("Wasn't running"))
        #expect(notLoaded.runner.calls == [["/bin/launchctl", "bootout", "gui/\(getuid())/com.example.agent"]])
    }

    @Test func refusedRequestsNeverReachTheRunner() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let h = Harness(fx)
        #expect(await h.send(.forgetPackageReceipt(id: "com.apple.pkg.Core")).status == .refused)
        #expect(await h.send(.removeWiFiNetwork(ssid: "-x")).status == .refused)
        #expect(h.runner.calls.isEmpty)
        let garbage = await h.service.reply(to: Data("{nope".utf8), from: fx.requester)
        #expect(garbage.status == .refused)
        let future = await h.service.reply(to: HelperWire.encode(HelperRequest(.flushDNS, version: 99))!, from: fx.requester)
        #expect(future.status == .refused)
        let unknown = await h.service.reply(to: Data(#"{"version":1,"operation":{"removeEverything":{}}}"#.utf8), from: fx.requester)
        #expect(unknown.status == .refused)
        #expect(h.runner.calls.isEmpty)
    }

    @Test func finderStyleNames() {
        #expect(HelperTrashMover.candidateNames("report.log", isFolder: false, limit: 3) == ["report.log", "report 2.log", "report 3.log"])
        #expect(HelperTrashMover.candidateNames("Tool.app", isFolder: true, limit: 2) == ["Tool.app", "Tool 2.app"])
        #expect(HelperTrashMover.candidateNames("com.example.cache", isFolder: true, limit: 2) == ["com.example.cache", "com.example.cache 2"])
        #expect(HelperTrashMover.candidateNames("README", isFolder: false, limit: 2) == ["README", "README 2"])
    }

    @Test func putBackSurvivesVolumeRenumberingAndRejectsLegacyWrongDevice() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let h = Harness(fx)
        try fx.file("/Library/Caches/com.example.renumber/blob", bytes: 4_096)
        try fx.dir("~/.Trash")
        let caches = fx.path("/Library/Caches")
        let movesURL = fx.resolve("/helper-state/moves.json")

        let moved = await h.send(.moveToTrash(path: "\(caches)/com.example.renumber", allowedRoot: caches))
        #expect(moved.status == .ok)
        var records = try JSONFile.decoder.decode([HelperMoveRecord].self, from: Data(contentsOf: movesURL))
        let first = try #require(records.first)
        #expect(first.volumeUUID != nil)
        records[0] = HelperMoveRecord(uid: first.uid, trashed: first.trashed, original: first.original,
                                      device: first.device + 1, inode: first.inode, date: first.date,
                                      volumeUUID: first.volumeUUID)
        try JSONFile.save(records, to: movesURL)

        let back = await Harness(fx).send(.restore(trashed: first.trashed, original: first.original, allowedRoot: caches))
        #expect(back.status == .ok)
        #expect(FileManager.default.fileExists(atPath: "\(caches)/com.example.renumber/blob"))

        let movedAgain = await Harness(fx).send(.moveToTrash(path: "\(caches)/com.example.renumber", allowedRoot: caches))
        #expect(movedAgain.status == .ok)
        records = try JSONFile.decoder.decode([HelperMoveRecord].self, from: Data(contentsOf: movesURL))
        let second = try #require(records.first)
        records[0] = HelperMoveRecord(uid: second.uid, trashed: second.trashed, original: second.original,
                                      device: second.device + 1, inode: second.inode, date: second.date,
                                      volumeUUID: nil)
        try JSONFile.save(records, to: movesURL)

        let refused = await Harness(fx).send(.restore(trashed: second.trashed, original: second.original, allowedRoot: caches))
        #expect(refused.status == .failed)
        #expect(PathUtils.lstatError(second.original) == ENOENT)
        #expect(PathUtils.lstatError(second.trashed) == 0)
    }

    @Test func unreadableOrUnwritableMoveStoreRefusesMovesAndBootoutBeforeLaunchctl() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let movesURL = fx.resolve("/helper-state/moves.json")
        let keptTrash = try fx.file("~/.Trash/kept", bytes: 8)
        let keptRecord = HelperMoveRecord(uid: getuid(), trashed: keptTrash.path, original: "/Library/Caches/kept",
                                          device: 1, inode: 2, date: Date(timeIntervalSince1970: 1_800_000_000))
        try JSONFile.save([keptRecord], to: movesURL)

        try fx.file("/Library/Caches/com.example.blocked/blob", bytes: 128)
        let plist = try fx.plist("/Library/LaunchDaemons/com.example.blocked.plist", ["Label": "com.example.blocked"])
        let caches = fx.path("/Library/Caches")

        // 1. Unreadable moves.json blocks moves and bootout before calling launchctl, then recovers when readable.
        fx.lock(movesURL)
        let h = Harness(fx)
        #expect(h.moves.lastError != nil)
        let blockedMove = await h.send(.moveToTrash(path: "\(caches)/com.example.blocked", allowedRoot: caches))
        #expect(blockedMove.status == .failed)
        #expect(PathUtils.lstatError("\(caches)/com.example.blocked/blob") == 0)
        let blockedBootout = await h.send(.bootoutAndTrashLaunchDaemon(label: "com.example.blocked", plist: plist.path))
        #expect(blockedBootout.status == .failed)
        #expect(PathUtils.lstatError(plist.path) == 0)
        #expect(h.runner.calls.isEmpty)

        chmod(movesURL.path, 0o600)
        #expect(HelperMoveStore(fileURL: movesURL).all == [keptRecord])
        let recoveredMove = await h.send(.moveToTrash(path: "\(caches)/com.example.blocked", allowedRoot: caches))
        #expect(recoveredMove.status == .ok && recoveredMove.warning == nil)
        #expect(h.moves.lastError == nil)
        #expect(h.moves.all.count == 2)

        // 2. Unwritable moves.json directory blocks moves and bootout before launchctl, then recovers when writable.
        let storeDir = movesURL.deletingLastPathComponent()
        chmod(storeDir.path, 0o555)
        defer { chmod(storeDir.path, 0o755) }
        try fx.file("/Library/Caches/com.example.unwritable/blob", bytes: 64)
        let unwritableMove = await h.send(.moveToTrash(path: "\(caches)/com.example.unwritable", allowedRoot: caches))
        #expect(unwritableMove.status == .failed)
        #expect(PathUtils.lstatError("\(caches)/com.example.unwritable/blob") == 0)
        let unwritableBootout = await h.send(.bootoutAndTrashLaunchDaemon(label: "com.example.blocked", plist: plist.path))
        #expect(unwritableBootout.status == .failed)
        #expect(PathUtils.lstatError(plist.path) == 0)
        #expect(h.runner.calls.isEmpty)

        chmod(storeDir.path, 0o755)
        let recoveredBootout = await h.send(.bootoutAndTrashLaunchDaemon(label: "com.example.blocked", plist: plist.path))
        #expect(recoveredBootout.status == .ok && recoveredBootout.warning == nil)
        #expect(h.runner.calls == [["/bin/launchctl", "bootout", "system/com.example.blocked"]])
        #expect(h.moves.lastError == nil)
    }
}
