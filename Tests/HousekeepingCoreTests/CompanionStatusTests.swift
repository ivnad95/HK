import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Companion status readers")
struct CompanionStatusTests {
    @Test(arguments: [(Int32(1), MemoryPressure.normal), (2, .warning), (4, .critical),
                      (0, .unknown), (3, .unknown), (99, .unknown), (-1, .unknown)])
    func memoryPressureParsing(value: Int32, expected: MemoryPressure) {
        #expect(MemoryPressure(sysctlValue: value) == expected)
    }

    @Test func memoryPressureOrderAndSteps() {
        #expect(MemoryPressure.unknown < .normal && MemoryPressure.normal < .warning && MemoryPressure.warning < .critical)
        #expect(MemoryPressure.allCases.map(\.step) == [0, 1, 2, 3])
    }

    @Test func memoryPressureReadsOnThisMac() {
        #expect(MemoryPressure.read() != .unknown)
    }

    @Test func availableSpacePrefersImportantUsage() {
        #expect(DiskStatus.preferredAvailable(important: 30, plain: 10) == 30)
        #expect(DiskStatus.preferredAvailable(important: 0, plain: 10) == 10) // reported 0 on some volumes
        #expect(DiskStatus.preferredAvailable(important: nil, plain: 10) == 10)
        #expect(DiskStatus.preferredAvailable(important: 0, plain: nil) == 0)
        #expect(DiskStatus.preferredAvailable(important: nil, plain: nil) == nil)
    }

    @Test func diskFractions() {
        let disk = DiskStatus(name: "Disk", total: 1_000, available: 250)
        #expect(disk.used == 750)
        #expect(disk.usedFraction == 0.75)
        #expect(DiskStatus(name: "Empty", total: 0, available: 0).usedFraction == 0)
        #expect(DiskStatus(name: "Odd", total: 100, available: 500).used == 0)
    }

    @Test func diskStatusOfFixtureVolume() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let disk = try #require(CompanionStatusReader(roots: fixture.roots).disk())
        #expect(disk.total > 0)
        #expect(disk.available > 0 && disk.available <= disk.total)
    }

    @Test func trashSizeCountsTopLevelItemsAndAllocatedBytes() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("~/.Trash/old.zip", bytes: 40_000)
        try fixture.file("~/.Trash/Project/a.txt", bytes: 9_000)
        try fixture.file("~/.Trash/Project/b/c.txt", bytes: 9_000)
        try fixture.file("~/.Trash/.DS_Store", bytes: 6_000)
        let status = CompanionStatusReader(roots: fixture.roots).trash()
        #expect(status.state == .measured)
        #expect(status.items == 2)
        let expected = FileWalker().measure([fixture.resolve("~/.Trash/old.zip"), fixture.resolve("~/.Trash/Project")])
            .reduce(Int64(0)) { $0 + $1.allocated }
        #expect(status.bytes == expected)
        #expect(status.bytes >= 58_000)
    }

    @Test func trashSymlinkIsNotFollowed() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("/outside/big.bin", bytes: 500_000)
        try fixture.symlink("~/.Trash/link-to-outside", to: fixture.resolve("/outside").path)
        let status = TrashStatus.measure(fixture.resolve("~/.Trash"))
        #expect(status.items == 1)
        #expect(status.bytes < 100_000)
    }

    @Test func emptyAndMissingTrash() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(TrashStatus.measure(fixture.resolve("~/.Trash")) == TrashStatus(state: .measured))
        try fixture.dir("~/.Trash")
        #expect(TrashStatus.measure(fixture.resolve("~/.Trash")) == TrashStatus(state: .measured))
    }

    @Test func unreadableTrashNeedsFullDiskAccess() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("~/.Trash/secret.bin", bytes: 4_000)
        fixture.lock(fixture.resolve("~/.Trash"))
        let status = CompanionStatusReader(roots: fixture.roots).trash()
        #expect(status.state == .needsFullDiskAccess)
        #expect(status.bytes == 0 && !status.isMeasured)
    }

    @Test func measuringTheTrashIsReadOnly() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("~/.Trash/a.bin", bytes: 3_000)
        try fixture.file("~/.Trash/folder/b.bin", bytes: 3_000)
        let before = try snapshot(fixture.root)
        _ = TrashStatus.measure(fixture.resolve("~/.Trash"))
        #expect(try snapshot(fixture.root) == before)
    }

    @Test func readerKeepsPreviousTrashWhenNotRemeasuring() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("~/.Trash/a.bin", bytes: 3_000)
        let previous = TrashStatus(state: .measured, bytes: 42, items: 7)
        let reader = CompanionStatusReader(roots: fixture.roots)
        #expect(reader.read(includeTrash: false, previousTrash: previous).trash == previous)
        #expect(reader.read(includeTrash: true, previousTrash: previous).trash?.items == 1)
    }

    private func snapshot(_ root: URL) throws -> [String: Date] {
        var result: [String: Date] = [:]
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        for case let url as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)! {
            result[url.path] = try url.resourceValues(forKeys: Set(keys)).contentModificationDate
        }
        return result
    }
}

@Suite("Companion folder monitor")
struct CompanionMonitorTests {
    @Test func coalescesABurstIntoOneCallback() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = try fixture.dir("~/.Trash")
        let counter = CompanionCounter()
        let monitor = FolderChangeMonitor(folder: folder, debounce: .milliseconds(150)) { counter.increment() }
        #expect(monitor.start() == .watching)
        for index in 0..<5 { try fixture.file("~/.Trash/item-\(index)", bytes: 10) }
        try await Task.sleep(for: .milliseconds(900))
        #expect(counter.value == 1)
        monitor.stop()
        #expect(!monitor.isWatching)
        try fixture.file("~/.Trash/after-stop", bytes: 10)
        try await Task.sleep(for: .milliseconds(400))
        #expect(counter.value == 1)
    }

    @Test func unreadableFolderNeedsPermission() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = try fixture.dir("~/.Trash")
        fixture.lock(folder)
        let monitor = FolderChangeMonitor(folder: folder) {}
        #expect(monitor.start() == .needsPermission)
        #expect(!monitor.isWatching)
    }

    @Test func missingFolderIsUnavailable() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let monitor = FolderChangeMonitor(folder: fixture.resolve("~/.Trash")) {}
        #expect(monitor.start() == .unavailable(String(cString: strerror(ENOENT))))
    }
}

final class CompanionCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
