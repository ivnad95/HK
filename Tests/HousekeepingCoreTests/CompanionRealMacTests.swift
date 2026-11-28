import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only status reading on the real Mac, for timing. Opt-in only:
/// `HK_REAL_SCAN=1 swift test --filter CompanionRealMac`. Never acts on anything (no Eject).
@Suite("CompanionRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct CompanionRealMacTests {
    @Test func statusReadTiming() {
        let reader = CompanionStatusReader(roots: .system)
        let clock = ContinuousClock()
        var cheap: CompanionStatus?
        let cheapTime = clock.measure { cheap = reader.read(includeTrash: false) }
        var full: CompanionStatus?
        let fullTime = clock.measure { full = reader.read(includeTrash: true) }
        let trashTime = clock.measure { _ = reader.trash() }
        guard let cheap, let full else { return }
        print("COMPANION cheap read (disk, memory, drives): \(cheapTime); full read incl. Trash: \(fullTime); Trash alone: \(trashTime)")
        if let disk = full.disk {
            print("  disk \(disk.name): \(disk.available) free of \(disk.total)")
        }
        print("  memory pressure: \(cheap.memory.title)")
        print("  trash: \(String(describing: full.trash))")
        for drive in full.drives {
            print("  drive \(drive.name) [\(drive.volumes.map(\.name).joined(separator: ", "))]: \(drive.available) free of \(drive.total)")
        }
    }

    /// M11 live dashboard readers and the menu-bar Clean scan (plan only; nothing is moved).
    @Test func liveDashboardTiming() async {
        let clock = ContinuousClock()
        var network = NetworkSample(time: 0, interfaces: [])
        let networkTime = clock.measure { network = NetworkCounters.read() }
        var interface: ActiveInterface?
        let interfaceTime = clock.measure { interface = NetworkCounters.activeInterface() }
        var memory: MemoryFigures?
        let memoryTime = clock.measure { memory = MemoryFigures.read() }
        let roots: Set<Int32> = [getpid(), getppid()]
        var footprints: [Int32: UInt64] = [:]
        let appsTime = clock.measure { footprints = MemoryApps.footprints(of: roots) }
        print("COMPANION network counters: \(networkTime) (\(network.interfaces.keys.sorted())); active interface: \(interfaceTime) (\(interface?.label ?? "none"))")
        print("COMPANION memory figures: \(memoryTime); used \(memory?.used ?? 0) of \(memory?.physical ?? 0), compressed \(memory?.compressed ?? 0)")
        print("COMPANION process tree footprints (all own processes walked): \(appsTime); \(footprints.count) roots measured")
        try? await Task.sleep(for: .seconds(1.5))
        if let rate = NetworkRates.rate(from: network, to: NetworkCounters.read()) {
            print("COMPANION rate over 1.5 s: down \(Int(rate.download)) B/s, up \(Int(rate.upload)) B/s")
        }
        let started = Date()
        let result = await CleanupScanner(roots: .system).scan()
        let plan = QuickCleanPlan(result: result)
        print("COMPANION clean scan: \(Date().timeIntervalSince(started)) s; safe junk \(plan.bytes) bytes in \(plan.count) items; top \(plan.top(3).map { "\($0.title) \($0.bytes)" })")
    }
}
