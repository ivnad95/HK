import AppKit
import HousekeepingCore
import os

/// M20: live CPU, GPU, temperatures, fans, battery and load for the menu-bar panel's Live tab. Sampled on
/// `CompanionLiveModel`'s loop, so only while the panel is open, and each reader only while what it feeds is shown:
/// - every tick (1.5 s): CPU (CPU tile on) and GPU (GPU tile on);
/// - every second tick: SMC sensors and fans (Temperature tile on), battery (Battery tile on), and load and thermal
///   pressure (CPU or Temperature detail open);
/// - every third tick, and only while the CPU detail is shown: the apps using the most CPU.
/// Nothing is read on the Clean and Drives tabs. All readers are read-only (see the Core files). The SMC connection is
/// open only while temperatures are shown; closing the panel releases it and forgets the baselines.
@MainActor @Observable
final class CompanionVitals {
    enum Tab: String, CaseIterable { case live, clean, drives }
    enum Vital: String, CaseIterable { case cpu, gpu, memory, temperature, network, battery, disk }

    struct TopApp: Identifiable, Equatable {
        let pid: Int32
        let name: String
        let bundleID: String?
        let percent: Double
        var id: Int32 { pid }
    }

    static let historyLength = 60
    /// Ticks (about 30 s) before trying the SMC again after it couldn't be opened or listed no sensors.
    static let sensorRetryTicks = 20

    var tab: Tab = .live {
        didSet { if tab != oldValue { Self.log.notice("panel tab: \(self.tab.rawValue, privacy: .public)") } }
    }
    var selected: Vital = .cpu
    /// The Live tab's tiles, in order (set by the tab from Settings → Menu).
    var tiles: [Vital] = []
    private(set) var cpu: CPUUsage?
    private(set) var cpuHistory = SampleHistory(capacity: historyLength)
    private(set) var coreKinds: [CoreKind] = []
    private(set) var gpu: GPUFigures?
    private(set) var gpuHistory = SampleHistory(capacity: historyLength)
    private(set) var sensors: SensorSnapshot?
    /// False while the SMC can't be opened or reports no temperature sensors (the tile then says so).
    private(set) var sensorsAvailable = true
    private(set) var temperatureHistory = SampleHistory(capacity: historyLength)
    private(set) var battery: BatteryStatus?
    /// Nil until the first read; false on Macs without a battery (the tile shows Disk instead).
    private(set) var hasBattery: Bool?
    private(set) var load: SystemLoad?
    private(set) var topApps: [TopApp] = []

    @ObservationIgnored private var ticks: [CoreTicks]?
    @ObservationIgnored private var reader: SensorReader?
    @ObservationIgnored private var nextSensorTry = 0
    @ObservationIgnored private var appTimes: (date: Date, times: [Int32: UInt64])?
    /// Moves on with every `reset()`, so a reading that finishes after the panel closed is dropped.
    @ObservationIgnored private var generation = 0
    private static let log = Logger(subsystem: "app.housekeeping", category: "companion")

    /// The detail card under the tiles: the selected tile, or the first one when that tile is off; nil when all are off.
    var detail: Vital? { Self.detail(selected: selected, tiles: tiles) }

    static func detail(selected: Vital, tiles: [Vital]) -> Vital? { tiles.contains(selected) ? selected : tiles.first }

    /// The tab to show: Drives falls back to Live once no drive is connected.
    func shownTab(drives: Int) -> Tab { tab == .drives && drives == 0 ? .live : tab }

    /// Tiles in a fixed order; Battery is left out on a Mac without one, Disk is independent of it.
    static func tiles(_ rows: MenuBarSettings, hasBattery: Bool?) -> [Vital] {
        var list: [Vital] = []
        if rows.showCPU { list.append(.cpu) }
        if rows.showGPU { list.append(.gpu) }
        if rows.showMemory { list.append(.memory) }
        if rows.showTemperatures { list.append(.temperature) }
        if rows.showNetwork { list.append(.network) }
        if rows.showBattery && hasBattery != false { list.append(.battery) }
        if rows.showFreeSpace { list.append(.disk) }
        return list
    }

    func sample(tick: Int) async {
        let started = generation
        let live = tab == .live
        let slow = tick % 2 == 0
        let detail = live ? self.detail : nil
        let wants = (cpu: live && tiles.contains(.cpu), gpu: live && tiles.contains(.gpu),
                     sensors: live && tiles.contains(.temperature), battery: live && tiles.contains(.battery),
                     load: detail == .cpu || detail == .temperature)
        // A reader that's off forgets its baseline, so turning it back on never averages over the gap.
        if !wants.cpu { ticks = nil }
        if detail != .cpu {
            appTimes = nil
            if !topApps.isEmpty { topApps = [] } // never shown stale when the CPU detail opens again
        }
        if !wants.sensors { reader = nil } // closes the SMC connection
        let apps = detail == .cpu && tick % 3 == 0
        guard wants.cpu || wants.gpu || (slow && (wants.sensors || wants.battery || wants.load)) || apps else { return }

        let roots = apps ? Self.regularApps() : []
        let reader = reader
        let tryOpen = wants.sensors && slow && reader == nil && tick >= nextSensorTry
        let reading = await runBlocking {
            let opened = tryOpen ? SensorReader() : nil
            let sensorReader = reader ?? opened
            return (ticks: wants.cpu ? CPULoad.readTicks() : nil, gpu: wants.gpu ? GPUStats.read() : nil,
                    sensors: slow && wants.sensors ? sensorReader?.read() : nil, opened: opened,
                    battery: slow && wants.battery ? BatteryStatus.read() : nil,
                    load: slow && wants.load ? SystemLoad.read() : nil,
                    appTimes: apps ? AppCPU.times(of: Set(roots.map(\.pid))) : nil)
        }
        guard generation == started else { return } // the panel closed while reading
        if tryOpen {
            if let opened = reading.opened, opened.hasSensors {
                self.reader = opened
                sensorsAvailable = true
            } else {
                sensorsAvailable = false
                nextSensorTry = tick + Self.sensorRetryTicks
                Self.log.notice("no SMC temperature sensors; trying again in about 30 s")
            }
        }
        if let new = reading.ticks {
            if coreKinds.count != new.count { coreKinds = CPULoad.coreKinds(count: new.count) }
            if let old = ticks, let usage = CPULoad.usage(from: old, to: new) {
                if cpu != usage { cpu = usage }
                cpuHistory.append(usage.total)
            }
            ticks = new
        }
        // M26 (P10): `@Observable` doesn't compare, so an unchanged value is never written back: `hasBattery` is read
        // by the whole Live tab, and a write re-ran its body every 3 s with nothing new.
        if let figures = reading.gpu {
            if gpu != figures { gpu = figures }
            gpuHistory.append(figures.load)
        }
        if let snapshot = reading.sensors {
            if sensors != snapshot { sensors = snapshot }
            if let hottest = snapshot.chipHottest { temperatureHistory.append(hottest) }
        }
        if slow && wants.battery {
            if battery != reading.battery { battery = reading.battery }
            let has = reading.battery != nil
            if hasBattery != has { hasBattery = has }
        }
        if let load = reading.load, self.load != load { self.load = load }
        if let times = reading.appTimes { updateTopApps(times, roots: roots) }
    }

    /// The panel closed: baselines, histories and the SMC connection go. The last figures stay on screen until the
    /// first new reading replaces them, so the cards keep their height and the window doesn't resize as it reopens.
    func reset() {
        generation += 1
        ticks = nil
        reader = nil // closes the SMC connection
        nextSensorTry = 0
        sensorsAvailable = true
        appTimes = nil
        cpuHistory.removeAll()
        gpuHistory.removeAll()
        temperatureHistory.removeAll()
    }

    func appTerminated(_ pid: Int32) {
        topApps.removeAll { $0.pid == pid }
    }

    private func updateTopApps(_ times: [Int32: UInt64], roots: [RunningAppInfo]) {
        let now = Date()
        defer { appTimes = (now, times) }
        guard let previous = appTimes else { return }
        let percents = AppCPU.percents(from: previous.times, to: times, seconds: now.timeIntervalSince(previous.date))
        let own = getpid()
        let top = roots.compactMap { app -> TopApp? in
            // Like the memory list: never apps Quit can't be offered for (Finder and the like).
            if let id = app.bundleID, MemoryApps.excludedBundleIDs.contains(id) { return nil }
            guard app.pid != own, let percent = percents[app.pid], percent >= 0.5 else { return nil }
            return TopApp(pid: app.pid, name: app.name, bundleID: app.bundleID, percent: percent)
        }
        .sorted { $0.percent > $1.percent }
        .prefix(3)
        .map { $0 }
        if topApps != top { topApps = top }
    }

    private static func regularApps() -> [RunningAppInfo] {
        CompanionLiveModel.regularApps()
    }
}
