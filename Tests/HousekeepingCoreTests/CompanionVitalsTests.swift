import Foundation
import IOKit.ps
import Testing
@testable import HousekeepingCore

/// M20: the pure parts of the live CPU, GPU, sensor and battery readers, on recorded values.
@Suite("CompanionVitals")
struct CompanionVitalsTests {
    @Test func cpuUsageFromTickDeltasSurvivesWrap() throws {
        let old = [CoreTicks(user: 100, system: 50, idle: 850, nice: 0),
                   CoreTicks(user: UInt32.max - 9, system: 0, idle: 0, nice: 0)]
        let new = [CoreTicks(user: 160, system: 70, idle: 870, nice: 0),   // 80 busy of 100
                   CoreTicks(user: 10, system: 0, idle: 80, nice: 0)]      // wrapped: 20 busy of 100
        let usage = try #require(CPULoad.usage(from: old, to: new))
        #expect(usage.cores == [0.8, 0.2])
        #expect(abs(usage.total - 0.5) < 1e-9 && abs(usage.user - 0.4) < 1e-9 && abs(usage.system - 0.1) < 1e-9)
        #expect(CPULoad.usage(from: old, to: Array(new.prefix(1))) == nil) // core count changed
        #expect(CPULoad.usage(from: old, to: old) == nil)                  // nothing ticked
    }

    @Test func gpuStatisticsParse() {
        let figures = GPUStats.parse(["Device Utilization %": 97, "Renderer Utilization %": 96, "Tiler Utilization %": 11,
                                      "In use system memory": 16_408_887_296])
        #expect(figures == GPUFigures(load: 0.97, renderer: 0.96, tiler: 0.11, memoryInUse: 16_408_887_296))
        #expect(GPUStats.parse(["Device Utilization %": 140])?.load == 1)
        #expect(GPUStats.parse(["Something else": 1]) == nil)
    }

    @Test func smcValuesDecode() {
        let flt = withUnsafeBytes(of: Float32(51.75)) { Array($0) }
        #expect(SMCDecoding.value(SMCValue(type: "flt ", bytes: flt)) == 51.75)
        #expect(SMCDecoding.value(SMCValue(type: "ui8 ", bytes: [2])) == 2)
        #expect(SMCDecoding.value(SMCValue(type: "ui16", bytes: [0x01, 0x02])) == 258)
        #expect(SMCDecoding.value(SMCValue(type: "ui32", bytes: [0, 0, 0x0D, 0x88])) == 3464)
        #expect(SMCDecoding.value(SMCValue(type: "sp78", bytes: [0x33, 0x80])) == 51.5)
        #expect(SMCDecoding.value(SMCValue(type: "sp78", bytes: [0xFF, 0x00])) == -1)
        #expect(SMCDecoding.value(SMCValue(type: "fpe2", bytes: [0x15, 0x00])) == 1344)
        #expect(SMCDecoding.value(SMCValue(type: "flt ", bytes: [1])) == nil)
        #expect(SMCDecoding.value(SMCValue(type: "ch8*", bytes: [65])) == nil)
        #expect(SMCDecoding.string(SMCDecoding.fourCC("Tp01")) == "Tp01")
    }

    @Test func sensorsGroupAndDropJunk() {
        let readings = SensorSnapshot.summarise([
            ("Tp01", 70), ("Tp05", 98.3), ("Te04", 66), ("Tg0f", 80), ("Tg0j", 72), ("TB0T", 37.2),
            ("Tp09", -9201), ("Tg1a", 400), ("TaLP", 25), ("Ts0P", 31),
        ], chip: .apple(generation: 4))
        #expect(readings.map(\.group) == [.cpuPerformance, .cpuEfficiency, .gpu, .battery])
        let cpu = readings[0]
        #expect(cpu.hottest == 98.3 && cpu.sensors == 2 && abs(cpu.average - 84.15) < 1e-9)
        #expect(readings[2].hottest == 80 && readings[2].sensors == 2)
        let snapshot = SensorSnapshot(temperatures: readings, fans: [])
        #expect(snapshot.chipHottest == 98.3) // the battery doesn't count as the chip
        #expect(SensorSnapshot.summarise([("Tp01", -50)], chip: .apple(generation: 4)).isEmpty)
    }

    /// Review fix: the key scheme differs per chip, so a key is only labelled where its meaning is known.
    @Test func sensorGroupsFollowTheChip() {
        #expect(ChipFamily(brand: "Apple M4 Pro") == .apple(generation: 4))
        #expect(ChipFamily(brand: "Apple M1") == .apple(generation: 1))
        #expect(ChipFamily(brand: "Apple M10 Max") == .apple(generation: 10))
        #expect(ChipFamily(brand: "Intel(R) Core(TM) i9-9980HK CPU @ 2.40GHz") == .intel)
        #expect(ChipFamily(brand: "") == .apple(generation: 0))
        func groups(_ chip: ChipFamily, _ keys: [String]) -> [SMCDecoding.Group?] {
            keys.map { SMCDecoding.group(of: $0, chip: chip) }
        }
        // M1/M2: efficiency cores are Tp keys too, so the CPU isn't split.
        #expect(groups(.apple(generation: 1), ["Tp09", "Tp01", "Tg05", "TB0T", "Te05"]) == [.cpu, .cpu, .gpu, .battery, nil])
        #expect(groups(.apple(generation: 2), ["Tp1h", "Tg0f"]) == [.cpu, .gpu])
        // M3: performance cores and GPU are Tf keys.
        #expect(groups(.apple(generation: 3), ["Te05", "Tf04", "Tf4A", "Tf14", "Tf2A", "Tg0f", "Tp01"])
                == [.cpuEfficiency, .cpuPerformance, .cpuPerformance, .gpu, .gpu, .gpu, nil])
        // M4 and later (and an unreadable generation).
        for chip in [ChipFamily.apple(generation: 4), .apple(generation: 5), .apple(generation: 0)] {
            #expect(groups(chip, ["Tp01", "Te05", "Tg0G", "TB1T", "Tf04"]) == [.cpuPerformance, .cpuEfficiency, .gpu, .battery, nil])
        }
        // Intel: sp78 keys, TC CPU and TG GPU (capital G).
        #expect(groups(.intel, ["TC0P", "TC1C", "TG0D", "Tg0D", "TB0T", "Tp01"]) == [.cpu, .cpu, .gpu, nil, .battery, nil])
        #expect(SMCDecoding.temperatureTypes == ["flt ", "sp78"])
        let intel = SensorSnapshot.summarise([("TC0P", 61.5), ("TC1C", 66), ("TG0D", 55)], chip: .intel)
        #expect(intel.map(\.group) == [.cpu, .gpu] && intel[0].hottest == 66)
        #expect(SensorSnapshot(temperatures: intel, fans: []).chipHottest == 66)
    }

    /// Device-tree CPU numbers come as numbers on current macOS, as little-endian bytes elsewhere.
    @Test func registryNumbers() {
        #expect(CPULoad.registryInt(NSNumber(value: 7)) == 7)
        #expect(CPULoad.registryInt(Data([0x0B, 0, 0, 0])) == 11)
        #expect(CPULoad.registryInt(Data([0x00, 0x01])) == 256)
        #expect(CPULoad.registryInt(Data()) == nil && CPULoad.registryInt("3") == nil && CPULoad.registryInt(nil) == nil)
    }

    /// The memory and CPU lists share one process walk; both read this process.
    @Test func oneProcessWalkFeedsBothLists() throws {
        let own = getpid()
        #expect((MemoryApps.footprints(of: [own])[own] ?? 0) > 0)
        #expect((AppCPU.times(of: [own])[own] ?? 0) > 0)
    }

    @Test func fanFraction() {
        #expect(FanReading(id: 0, rpm: 1_344, minimum: 1_350, maximum: 5_777).fraction == 0)
        #expect(abs(FanReading(id: 1, rpm: 3_563.5, minimum: 1_350, maximum: 5_777).fraction - 0.5) < 1e-9)
        #expect(FanReading(id: 2, rpm: 9_000, minimum: 1_350, maximum: 5_777).fraction == 1)
        #expect(FanReading(id: 3, rpm: 900, minimum: 0, maximum: 0).fraction == 0)
    }

    @Test func smcCodeCanOnlyRead() throws {
        // Read (5), key by index (8) and key info (9) only; the SMC's write command (6) must never exist here.
        #expect(SMCConnection.Command.allCases.map(\.rawValue) == [5, 8, 9])
        let source = try String(contentsOfFile: #filePath.replacingOccurrences(
            of: "Tests/HousekeepingCoreTests/CompanionVitalsTests.swift",
            with: "Sources/HousekeepingCore/Companion/SMCSensors.swift"), encoding: .utf8)
        #expect(!source.contains("writeKey") && !source.contains("= 6"))
        #expect(source.components(separatedBy: "IOConnectCallStructMethod(").count == 2) // one call site
    }

    @Test func batteryParses() throws {
        let charging: [String: Any] = [kIOPSCurrentCapacityKey: 14, kIOPSMaxCapacityKey: 100, kIOPSIsChargingKey: true,
                                       kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSTimeToFullChargeKey: 95]
        let registry: [String: Any] = ["Voltage": 11_891, "Amperage": 8_498, "CycleCount": 410,
                                       "AppleRawMaxCapacity": 6_000, "DesignCapacity": 6_250]
        let status = try #require(BatteryStatus.parse(source: charging, registry: registry))
        #expect(status.level == 0.14 && status.state == .charging && status.minutesRemaining == 95 && status.cycles == 410)
        #expect(abs((status.watts ?? 0) - 101.05) < 0.01 && status.health == 0.96)

        // Discharging, with the current handed over as an unsigned 64-bit number.
        let unsigned = NSNumber(value: UInt64(bitPattern: -1_200))
        let onBattery: [String: Any] = [kIOPSCurrentCapacityKey: 80, kIOPSMaxCapacityKey: 100, kIOPSIsChargingKey: false,
                                        kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue, kIOPSTimeToEmptyKey: -1]
        let draining = try #require(BatteryStatus.parse(source: onBattery, registry: ["Voltage": 12_000, "Amperage": unsigned]))
        #expect(draining.state == .discharging && draining.minutesRemaining == nil)
        #expect(abs((draining.watts ?? 0) + 14.4) < 0.01 && draining.health == nil && draining.cycles == nil)

        #expect(BatteryStatus.parse(source: [:], registry: [:]) == nil) // a desktop Mac
    }

    @Test func appCPUPercent() {
        let percents = AppCPU.percents(from: [10: 1_000_000_000, 11: 5_000, 12: 9_000],
                                       to: [10: 2_500_000_000, 11: 5_000, 13: 1], seconds: 1.5)
        #expect(percents[10] == 100 && percents[11] == 0 && percents[12] == nil && percents[13] == nil)
    }
}

/// Opt-in: `HK_REAL_SCAN=1 swift test --filter CompanionVitalsRealMac`. Reads only.
@Suite("CompanionVitalsRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct CompanionVitalsRealMacTests {
    @Test func readEverythingOnce() throws {
        func timed<T>(_ name: String, _ work: () -> T) -> T {
            let start = ContinuousClock.now
            let value = work()
            print("VITALS \(name): \(ContinuousClock.now - start)")
            return value
        }
        let first = timed("cpu ticks") { CPULoad.readTicks() } ?? []
        Thread.sleep(forTimeInterval: 1)
        let usage = CPULoad.usage(from: first, to: CPULoad.readTicks() ?? [])
        let kinds = CPULoad.coreKinds(count: first.count)
        print("  cpu \(usage.map { String(format: "%.0f%%", $0.total * 100) } ?? "-") cores \(first.count) "
              + "P \(kinds.filter { $0 == .performance }.count) E \(kinds.filter { $0 == .efficiency }.count)")
        let gpu = timed("gpu") { GPUStats.read() }
        print("  gpu \(gpu.map { String(format: "%.0f%%", $0.load * 100) } ?? "-")")
        let reader = timed("smc open + discovery") { SensorReader() }
        if let reader {
            _ = timed("smc reopen (cached keys)") { SensorReader() }
            let snapshot = timed("smc read") { reader.read() }
            for t in snapshot.temperatures {
                print(String(format: "  %@: hottest %.1f °C, average %.1f °C, %d sensors", t.group.rawValue, t.hottest, t.average, t.sensors))
            }
            for fan in snapshot.fans { print(String(format: "  fan %d: %.0f rpm (%.0f%%)", fan.id, fan.rpm, fan.fraction * 100)) }
        }
        let battery = timed("battery") { BatteryStatus.read() }
        print("  battery \(String(describing: battery))")
        let load = timed("load") { SystemLoad.read() }
        print("  load \(load.averages) uptime \(Int(load.uptime / 3600)) h thermal \(load.thermal)")
        let roots = Set(NSWorkspaceProxy.regularApps())
        let before = timed("app cpu times") { AppCPU.times(of: roots) }
        Thread.sleep(forTimeInterval: 1)
        let top = AppCPU.percents(from: before, to: AppCPU.times(of: roots), seconds: 1).sorted { $0.value > $1.value }.prefix(3)
        print("  top cpu: \(top.map { "\($0.key)=\(String(format: "%.0f", $0.value))%" })")
    }
}

/// Test-only: PIDs of the regular apps (via `ps`-free LaunchServices-free means: every same-user process).
enum NSWorkspaceProxy {
    static func regularApps() -> [Int32] { MemoryApps.allPIDs().filter { $0 > 1 } }
}
