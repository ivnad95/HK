import Foundation
import Testing
@testable import HousekeepingCore

/// Counts readings and serves a disk figure the test can move.
final class DiskSpaceProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var available: Int64 = 100_000_000_000
    private var diskReads = 0
    private var trashReads = 0
    let trashFolder: URL?

    init(trashFolder: URL? = nil) { self.trashFolder = trashFolder }

    var disks: Int { lock.withLock { diskReads } }
    var trashes: Int { lock.withLock { trashReads } }
    func setAvailable(_ value: Int64) { lock.withLock { available = value } }

    var readers: DiskSpaceMonitor.Readers {
        DiskSpaceMonitor.Readers(
            disk: { [self] in
                lock.withLock {
                    diskReads += 1
                    return DiskStatus(name: "Probe", total: 500_000_000_000, available: available)
                }
            },
            trash: { [self] in
                lock.withLock { trashReads += 1 }
                return trashFolder.map(TrashStatus.measure) ?? TrashStatus(state: .measured)
            })
    }
}

/// Polls until `condition` holds (up to `timeout`); other workers compile on this Mac, so timings are generous.
func eventually(timeout: Duration = .seconds(4), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@Suite("Disk space monitor", .serialized)
struct DiskSpaceMonitorTests {
    private static let fast = DiskSpaceMonitor.Timing(interval: .milliseconds(80), leeway: .milliseconds(5),
                                                      debounce: .milliseconds(150), settle: .seconds(30))

    @Test func readingIsFreshEveryTime() throws {
        // URL objects cache resource values: reading through the same URL used to return the first figure forever.
        let fixture = try Fixture()
        defer { fixture.remove() }
        let url = fixture.root
        let before = try #require(DiskStatus.read(url))
        let blob = try fixture.file("/blob.bin", bytes: 32_000_000)
        let handle = try FileHandle(forWritingTo: blob)
        _ = fcntl(handle.fileDescriptor, F_FULLFSYNC)
        try handle.close()
        Thread.sleep(forTimeInterval: 0.5)
        let after = try #require(DiskStatus.read(url))
        #expect(before.available != after.available || before.plainAvailable != after.plainAvailable)
        #expect(after.plainAvailable != nil)
    }

    @Test func pausesWhileNothingIsVisibleAndResumes() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = DiskSpaceProbe()
        let monitor = DiskSpaceMonitor(roots: fixture.roots, readers: probe.readers, timing: Self.fast)
        try await Task.sleep(for: .milliseconds(300))
        #expect(probe.disks == 0 && !monitor.isTicking)

        monitor.setVisible(true, consumer: "sidebar")
        #expect(await eventually { probe.disks >= 4 }) // one at once, then every 80 ms
        #expect(monitor.isTicking)

        monitor.setVisible(true, consumer: "menu-bar")
        monitor.setVisible(false, consumer: "sidebar")
        #expect(monitor.isTicking) // the menu bar is still showing it

        monitor.setVisible(false, consumer: "menu-bar")
        #expect(!monitor.isTicking)
        let paused = probe.disks
        try await Task.sleep(for: .milliseconds(400))
        #expect(probe.disks <= paused + 1) // at most the reading that was already running

        let resumedFrom = probe.disks
        monitor.setVisible(true, consumer: "space-lens")
        #expect(await eventually(timeout: .seconds(1)) { probe.disks > resumedFrom }) // at once, not after 80 ms
        monitor.stop()
        #expect(!monitor.isTicking)
    }

    @Test func requestsWhilePausedAreDroppedButRefreshAlwaysReads() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = DiskSpaceProbe()
        let monitor = DiskSpaceMonitor(roots: fixture.roots, readers: probe.readers, timing: Self.fast)
        monitor.request(.activation)
        monitor.request(.volumes)
        try await Task.sleep(for: .milliseconds(250))
        #expect(probe.disks == 0)
        #expect(monitor.latest == nil)
        let snapshot = await monitor.refresh(trash: true)
        #expect(snapshot.sequence == 1 && snapshot.disk?.available == 100_000_000_000)
        #expect(snapshot.trash == TrashStatus(state: .measured))
        #expect(probe.disks == 1 && probe.trashes == 1)
    }

    @Test func reportsChangesFromFiftyMegabytes() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = DiskSpaceProbe()
        let monitor = DiskSpaceMonitor(roots: fixture.roots, readers: probe.readers, timing: Self.fast)
        #expect(await monitor.refresh().change == nil)
        probe.setAvailable(100_030_000_000)
        #expect(await monitor.refresh().change == nil)
        probe.setAvailable(101_230_000_000)
        #expect(await monitor.refresh().change == 1_230_000_000)
        probe.setAvailable(100_930_000_000)
        #expect(await monitor.refresh().change == -300_000_000)
        #expect(await monitor.refresh().change == nil)
    }

    @Test func trashWatchCoalescesABurstAndSeesEmptying() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let trash = try fixture.dir("~/.Trash")
        let probe = DiskSpaceProbe(trashFolder: trash)
        let monitor = DiskSpaceMonitor(roots: fixture.roots, readers: probe.readers, timing: Self.fast)
        monitor.setBackgroundInterest(true, owner: "notifications")
        #expect(await eventually { probe.trashes == 1 && monitor.isWatchingTrash })
        #expect(!monitor.isTicking) // background interest watches, it doesn't poll

        for index in 0..<6 { try fixture.file("~/.Trash/moved-\(index).bin", bytes: 4_000) }
        #expect(await eventually { monitor.latest?.trash?.items == 6 })
        try await Task.sleep(for: .milliseconds(500))
        #expect(probe.trashes == 2) // six moves, one re-measure

        // Emptying the Trash in Finder deletes everything inside it.
        for index in 0..<6 { try FileManager.default.removeItem(at: trash.appendingPathComponent("moved-\(index).bin")) }
        #expect(await eventually { monitor.latest?.trash?.items == 0 })
        try await Task.sleep(for: .milliseconds(500))
        #expect(probe.trashes == 3)

        monitor.setBackgroundInterest(false, owner: "notifications")
        #expect(!monitor.isWatchingTrash)
        try fixture.file("~/.Trash/after-stop.bin", bytes: 10)
        try await Task.sleep(for: .milliseconds(500))
        #expect(probe.trashes == 3)
    }

    @Test func ledgerWatchIgnoresOtherFilesInTheDataFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = DiskSpaceProbe()
        try fixture.dir("~/Library/Application Support/Housekeeping")
        let monitor = DiskSpaceMonitor(roots: fixture.roots, readers: probe.readers, timing: Self.fast)
        monitor.setBackgroundInterest(true, owner: "notifications")
        #expect(await eventually { probe.trashes == 1 && monitor.isWatchingLedger })

        try Data("{}".utf8).write(to: fixture.roots.appData.appendingPathComponent("settings.json"), options: .atomic)
        try await Task.sleep(for: .milliseconds(500))
        #expect(probe.trashes == 1)

        try Data("[]".utf8).write(to: monitor.ledgerFile, options: .atomic)
        #expect(await eventually { probe.trashes == 2 })
        monitor.stop()
    }

    @Test func movingToTheTrashRewritesTheWatchedLedger() async throws {
        // The ledger path is duplicated from `TrashService(roots:)`; this keeps the two in step. Moves one fixture
        // file to the real Trash (as the Trash service tests do) and always puts it back.
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try fixture.file("~/Library/Caches/com.example.cache/blob.bin", bytes: 2_000)
        let service = TrashService(roots: fixture.roots)
        let probe = DiskSpaceProbe()
        try fixture.dir("~/Library/Application Support/Housekeeping")
        let monitor = DiskSpaceMonitor(roots: fixture.roots, readers: probe.readers, timing: Self.fast)
        monitor.setBackgroundInterest(true, owner: "test")
        #expect(await eventually { probe.trashes == 1 && monitor.isWatchingLedger })

        let outcome = service.moveToTrash([TrashRequest(url: file, allowedRoot: fixture.resolve("~/Library/Caches"))],
                                          module: .cleanup)
        defer { _ = service.undo(batch: outcome.batch) }
        #expect(outcome.moved.count == 1)
        #expect(await eventually { probe.trashes == 2 })
        let undo = service.undo(batch: outcome.batch)
        #expect(undo.restored.count == 1)
        #expect(await eventually { probe.trashes == 3 }) // Put Back rewrites it too
        monitor.stop()
    }

    @Test func deniedTrashNeedsFullDiskAccess() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("~/.Trash/secret.bin", bytes: 4_000)
        fixture.lock(fixture.resolve("~/.Trash"))
        let monitor = DiskSpaceMonitor(roots: fixture.roots, timing: Self.fast)
        monitor.setBackgroundInterest(true, owner: "test")
        let snapshot = await monitor.refresh(trash: true)
        #expect(snapshot.trash?.state == .needsFullDiskAccess)
        #expect(TrashUsage.note(snapshot.trash) == "Measuring the \(TrashWording.name) needs Full Disk Access")
        #expect(snapshot.disk != nil) // the free space still reads
        #expect(!monitor.isWatchingTrash)
        monitor.stop()
    }

    @Test func liveReadersMeasureTheFixtureTrash() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("~/.Trash/old.zip", bytes: 40_000)
        try fixture.file("~/.Trash/.DS_Store", bytes: 6_000)
        let monitor = DiskSpaceMonitor(roots: fixture.roots, timing: Self.fast)
        let snapshot = await monitor.refresh(trash: true)
        #expect(snapshot.trash?.items == 1)
        #expect((snapshot.trash?.bytes ?? 0) >= 40_000)
        let disk = try #require(snapshot.disk)
        #expect(disk.total > 0 && disk.available > 0)
    }

    @Test func aReplacedTrashFolderIsWatchedAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let trash = try fixture.dir("~/.Trash")
        let probe = DiskSpaceProbe(trashFolder: trash)
        let monitor = DiskSpaceMonitor(roots: fixture.roots, readers: probe.readers, timing: Self.fast)
        monitor.setBackgroundInterest(true, owner: "test")
        #expect(await eventually { monitor.isWatchingTrash })

        try FileManager.default.removeItem(at: trash)
        #expect(await eventually { !monitor.isWatchingTrash })
        try fixture.dir("~/.Trash")
        monitor.request(.activation) // the next reading starts watching the new folder
        #expect(await eventually { monitor.isWatchingTrash })
        try fixture.file("~/.Trash/new.bin", bytes: 10)
        #expect(await eventually { monitor.latest?.trash?.items == 1 })
        monitor.stop()
    }

    @Test func emptyDataFolderAndMissingTrashAreRetriedNotErrors() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let monitor = DiskSpaceMonitor(roots: fixture.roots, timing: Self.fast)
        monitor.setBackgroundInterest(true, owner: "test")
        let first = await monitor.refresh()
        #expect(first.trash == TrashStatus(state: .measured)) // no Trash folder yet: empty, not an error
        #expect(!monitor.isWatchingTrash && !monitor.isWatchingLedger)
        try fixture.dir("~/.Trash")
        try fixture.dir("~/Library/Application Support/Housekeeping")
        _ = await monitor.refresh()
        #expect(monitor.isWatchingTrash && monitor.isWatchingLedger)
        monitor.stop()
    }

    @Test func knowsWhichPathsAreOnTheMonitoredDisk() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = try fixture.dir("~/Documents")
        #expect(DiskSpaceMonitor.readsDisk(of: folder, roots: fixture.roots))
        #expect(!DiskSpaceMonitor.readsDisk(of: fixture.resolve("/does/not/exist"), roots: fixture.roots))
    }
}
