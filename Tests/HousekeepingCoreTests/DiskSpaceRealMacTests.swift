import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only disk and Trash readings on the real Mac, for timing. Opt-in only:
/// `HK_REAL_SCAN=1 swift test --filter DiskSpaceRealMac`. Never moves, writes or empties anything.
@Suite("DiskSpaceRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct DiskSpaceRealMacTests {
    @Test func readingTiming() async throws {
        let roots = Roots.system
        let clock = ContinuousClock()
        var disk: DiskStatus?
        let diskTime = clock.measure { disk = DiskStatus.read(roots.root) }
        var repeated: [Duration] = []
        for _ in 0..<5 { repeated.append(clock.measure { _ = DiskStatus.read(roots.root) }) }
        var trash = TrashStatus(state: .measured)
        let trashTime = clock.measure { trash = TrashUsage.measure(roots) }
        let monitor = DiskSpaceMonitor(roots: roots)
        let start = clock.now
        let snapshot = await monitor.refresh(trash: true)
        let monitorTime = clock.now - start
        let disk1 = try #require(disk)
        print("DISKSPACE disk read: \(diskTime) (then \(repeated.map { "\($0)" }.joined(separator: ", ")))")
        print("  \(disk1.name): \(DiskSpaceFormat.free(disk1.available)) \(DiskSpaceFormat.total(disk1.total)), plain free \(disk1.plainAvailable.map { DiskSpaceFormat.bytes($0) } ?? "?")")
        print("  purgeable note: \(DiskSpaceFormat.purgeableNote(disk1) ?? "none")")
        print("  Trash measure: \(trashTime): \(trash.state) \(trash.items) items, \(DiskSpaceFormat.bytes(trash.bytes)); note: \(TrashUsage.note(trash) ?? "none")")
        print("  monitor refresh incl. Trash: \(monitorTime), sequence \(snapshot.sequence)")
        monitor.stop()
    }
}
