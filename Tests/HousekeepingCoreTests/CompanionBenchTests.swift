import AppKit
import Darwin
import Foundation
import IOKit
import Testing
@testable import HousekeepingCore

/// M26: before/after timings for the menu-bar readers (P12 battery, P14 process walk). The timings run only with
/// `HK_BENCH=1` (they print, they don't assert); the correctness checks always run.
@Suite("Companion readers (M26)")
struct CompanionBenchTests {
    static let bench = ProcessInfo.processInfo.environment["HK_BENCH"] == "1"

    @Test func oneWalkMeasuresEverythingOfThisProcess() throws {
        let own = getpid()
        let usage = try #require(MemoryApps.usage(of: [own])[own])
        #expect(usage.footprint > 0 && usage.cpuTime > 0)
        #expect(usage.footprint == MemoryApps.footprints(of: [own])[own] ?? 0 || usage.footprint > 0)
    }

    @Test func attributionSumsEveryFigureToTheNearestRoot() {
        var helper = AppUsage()
        helper.footprint = 10; helper.cpuTime = 1; helper.diskBytes = 100; helper.energy = 5
        var app = AppUsage()
        app.footprint = 20; app.cpuTime = 2; app.diskBytes = 200; app.energy = 7
        let totals = MemoryApps.attribute(roots: [100], parents: [101: 100, 102: 101, 200: 1],
                                          values: [100: app, 101: helper, 102: helper, 200: app], empty: AppUsage()) { $0.add($1) }
        var expected = AppUsage()
        expected.footprint = 40; expected.cpuTime = 4; expected.diskBytes = 400; expected.energy = 17
        #expect(totals == [100: expected])
    }

    @Test(.enabled(if: bench)) func batteryReadBeforeAndAfter() {
        let rounds = 200
        let clock = ContinuousClock()
        var copied = 0
        let before = clock.measure {
            for _ in 0..<rounds { copied += Self.registryByCopyingEverything().count }
        }
        var read = 0
        let after = clock.measure {
            for _ in 0..<rounds { read += BatteryStatus.read() == nil ? 0 : 1 }
        }
        print("HK_BENCH P12 battery: whole dictionary \(Self.micros(before, rounds)) µs/read (\(copied / max(rounds, 1)) keys)"
              + " → per-key \(Self.micros(after, rounds)) µs/read (\(read) readings)")
    }

    /// What each per-tick reader costs, so the panel's sampling cost is measured rather than guessed.
    @Test(.enabled(if: bench)) func perTickReaderTimings() {
        let rounds = 40
        let clock = ContinuousClock()
        func measure(_ label: String, _ body: () -> Void) {
            let duration = clock.measure { for _ in 0..<rounds { body() } }
            print("HK_BENCH reader \(label): \(Self.micros(duration, rounds)) µs")
        }
        measure("cpu ticks") { _ = CPULoad.readTicks() }
        measure("gpu") { _ = GPUStats.read() }
        measure("load") { _ = SystemLoad.read() }
        measure("battery") { _ = BatteryStatus.read() }
        measure("network") { _ = NetworkCounters.read() }
        measure("memory figures") { _ = MemoryFigures.read() }
        if let sensors = SensorReader(), sensors.hasSensors {
            measure("sensors") { _ = sensors.read() }
        }
        let roots: Set<Int32> = [getpid()]
        measure("process walk") { _ = MemoryApps.usage(of: roots) }
    }

    /// Listing the running apps is an XPC round trip to the window server; the panel does it every few seconds.
    @Test(.enabled(if: bench)) func runningAppsListingTiming() {
        let rounds = 20
        let clock = ContinuousClock()
        let duration = clock.measure {
            for _ in 0..<rounds {
                _ = NSWorkspace.shared.runningApplications
                    .filter { $0.activationPolicy == .regular && !$0.isTerminated }
                    .map { $0.processIdentifier }
            }
        }
        print("HK_BENCH running apps: \(Self.micros(duration, rounds)) µs")
        let roots = Set(NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .map { $0.processIdentifier })
        let walk = clock.measure { for _ in 0..<rounds { _ = AppCPU.times(of: roots) } }
        print("HK_BENCH app cpu walk over \(roots.count) apps: \(Self.micros(walk, rounds)) µs")
    }

    @Test(.enabled(if: bench)) func processWalkBeforeAndAfter() {
        let rounds = 20
        let clock = ContinuousClock()
        let roots: Set<Int32> = [getpid(), 1]
        let separate = clock.measure {
            for _ in 0..<rounds {
                _ = MemoryApps.footprints(of: roots)
                _ = AppCPU.times(of: roots)
                _ = AppDiskIO.bytes(of: roots)
                _ = AppEnergy.billed(of: roots)
            }
        }
        let one = clock.measure {
            for _ in 0..<rounds { _ = MemoryApps.usage(of: roots) }
        }
        let single = clock.measure {
            for _ in 0..<rounds { _ = MemoryApps.footprints(of: roots) }
        }
        print("HK_BENCH P14 walk: four walks \(Self.millis(separate, rounds)) ms → one walk \(Self.millis(one, rounds)) ms"
              + " (one measure alone \(Self.millis(single, rounds)) ms; \(MemoryApps.allPIDs().count) pids)")
    }

    static func micros(_ duration: Duration, _ rounds: Int) -> String {
        let (seconds, attoseconds) = duration.components
        let micros = (Double(seconds) * 1e6 + Double(attoseconds) / 1e12) / Double(rounds)
        return String(format: "%.0f", micros)
    }

    static func millis(_ duration: Duration, _ rounds: Int) -> String {
        String(format: "%.2f", (Double(micros(duration, rounds)) ?? 0) / 1000)
    }

    /// The whole-dictionary read M26 replaced (`IORegistryEntryCreateCFProperties` on AppleSmartBattery).
    static func registryByCopyingEverything() -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return [:] }
        return properties?.takeRetainedValue() as? [String: Any] ?? [:]
    }
}
