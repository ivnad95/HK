import AppKit
import HousekeepingCore
import os
import SwiftUI

/// Live readings for the menu-bar window: network speed, memory and the apps holding the most memory.
/// Sampling runs only while the window is on screen; closing it stops the loop and forgets the samples.
@MainActor @Observable
final class CompanionLiveModel {
    enum QuitState: Equatable {
        /// Asked to quit; the app may show its own "save changes?" first.
        case asked
        /// Still open a while after asking (usually waiting for the user to save).
        case stillOpen
        case refused(String)
    }

    static let interval: Duration = .milliseconds(1500)
    static let intervalSeconds = 1.5
    /// About a minute of history.
    static let historyLength = 42
    static let appLimit = 4
    /// Rows under 1 KB/s or 0.05 W would show as "0 B/s" / "0.0 W", so they're left out (like the CPU list's 0.5 %).
    static let minimumBytesPerSecond = 1_024.0
    static let minimumWatts = 0.05

    /// M23: one app in the disk or energy list: bytes per second, or watts.
    struct ResourceApp: Identifiable, Equatable {
        let pid: Int32
        let name: String
        let bundleID: String?
        let value: Double
        var id: Int32 { pid }
        /// For `MemoryAppRow` (icon, Quit).
        var memoryApp: MemoryApp { MemoryApp(pid: pid, bundleID: bundleID, name: name, footprint: 0) }
    }

    private(set) var isLive = false
    private(set) var rate: NetworkRate?
    private(set) var download = SampleHistory(capacity: historyLength)
    private(set) var upload = SampleHistory(capacity: historyLength)
    private(set) var interface: ActiveInterface?
    private(set) var interfaceKnown = false
    private(set) var memory: MemoryFigures?
    /// Used memory as a fraction of installed memory.
    private(set) var memoryHistory = SampleHistory(capacity: historyLength)
    private(set) var apps: [MemoryApp] = []
    private(set) var appsLoaded = false
    /// M23: the apps moving the most bytes to and from disk, sampled only while the Disk detail is open on the Live tab.
    private(set) var diskApps: [ResourceApp] = []
    /// M23: the apps billed the most energy, sampled only while the Battery detail is open on the Live tab.
    private(set) var energyApps: [ResourceApp] = []
    private(set) var quitStates: [Int32: QuitState] = [:]
    private(set) var samples = 0
    /// M20: CPU, GPU, temperatures, fans, battery and load, sampled on the same loop.
    let vitals = CompanionVitals()
    /// The "Free Memory" list is open (kept across opens of the window).
    /// The app list under Memory is open. M19: per-app footprints are only swept while it is (Stats, MIT, reads what
    /// a popup shows only while it's shown); opening it refreshes at once.
    var showsApps = false {
        didSet { if showsApps && !oldValue && isLive { Task { await refreshApps() } } }
    }

#if HOUSEKEEPER_DEV
    /// Development builds under a fixture root: Quit is refused, so a test run never quits a real app.
    let isDevelopmentRoot: Bool
#endif
    /// A second check from the window itself, so a missed "closed" notification can't keep the loop alive.
    @ObservationIgnored var windowIsVisible: (@MainActor () -> Bool)?
    /// Called when that probe finds the window gone, so the owner records it as closed.
    @ObservationIgnored var onWindowGone: (@MainActor () -> Void)?
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// Moves on with every start and stop. A loop or reading from an earlier opening sees a different number and
    /// drops what it read, so two loops never sample at once and a late reading never lands after a close.
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var previous: NetworkSample?
    @ObservationIgnored private var diskBaseline: (date: Date, bytes: [Int32: UInt64])?
    @ObservationIgnored private var energyBaseline: (date: Date, nanojoules: [Int32: UInt64])?
    @ObservationIgnored private var icons: [Int32: NSImage] = [:]
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?
    private static let log = Logger(subsystem: "app.housekeeping", category: "companion")

#if HOUSEKEEPER_DEV
    init(isDevelopmentRoot: Bool) {
        self.isDevelopmentRoot = isDevelopmentRoot
    }
#else
    init() {}
#endif

    func setVisible(_ visible: Bool) {
        if visible { start() } else { stop() }
    }

    private func start() {
        guard loop == nil else { return }
        session += 1
        let session = session
        isLive = true
        Self.log.notice("live sampling started")
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { self?.appTerminated(pid) }
        }
        loop = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self, self.session == session else { return }
                if tick > 0, let check = self.windowIsVisible, !check() {
                    Self.log.notice("menu-bar window is gone; stopping live sampling")
                    self.stop()
                    self.onWindowGone?()
                    return
                }
                let live = self.vitals.tab == .live
                let detail = live ? self.vitals.detail : nil
                let wantsNetwork = live && self.vitals.tiles.contains(.network)
                let wantsMemory = live && self.vitals.tiles.contains(.memory)
                if !wantsNetwork { self.previous = nil }
                // M23: disk and energy lists the same way, each only while its detail is shown; never stale when reopened.
                if detail != .disk { self.diskBaseline = nil; if !self.diskApps.isEmpty { self.diskApps = [] } }
                if detail != .battery { self.energyBaseline = nil; if !self.energyApps.isEmpty { self.energyApps = [] } }
                await self.sample(network: wantsNetwork,
                                  memory: wantsMemory,
                                  apps: self.showsApps && detail == .memory && tick % 3 == 0,
                                  // The first reading right away (a baseline), so the list shows after one more.
                                  disk: detail == .disk && (tick % 3 == 0 || self.diskBaseline == nil),
                                  energy: detail == .battery && (tick % 3 == 0 || self.energyBaseline == nil),
                                  interface: wantsNetwork && (!self.interfaceKnown || tick % 8 == 0), session: session)
                guard self.session == session else { return }
                await self.vitals.sample(tick: tick)
                tick += 1
                // Tolerance lets macOS batch this wake-up with others (Stats uses a 200 ms leeway too).
                try? await Task.sleep(for: Self.interval, tolerance: .milliseconds(200))
            }
        }
    }

    private func stop() {
        guard loop != nil else { return }
        Self.log.notice("live sampling stopped after \(self.samples) samples")
        loop?.cancel()
        loop = nil
        session += 1
        if let terminationObserver { NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver) }
        terminationObserver = nil
        isLive = false
        previous = nil
        rate = nil
        download.removeAll()
        upload.removeAll()
        memoryHistory.removeAll()
        quitStates = [:]
        diskBaseline = nil
        energyBaseline = nil
        diskApps = []
        energyApps = []
        vitals.reset()
    }

    // MARK: Sampling

    private func sample(network includeNetwork: Bool, memory includeMemory: Bool,
                        apps includeApps: Bool, disk includeDisk: Bool, energy includeEnergy: Bool,
                        interface includeInterface: Bool, session: Int) async {
        let needsApps = includeApps || includeDisk || includeEnergy
        guard includeNetwork || includeMemory || needsApps || includeInterface else {
            samples += 1
            return
        }
        let running = needsApps ? Self.regularApps() : []
        let roots = Set(running.map(\.pid))
        let reading = await runBlocking {
            // M26 (P14): one process walk serves the memory, disk and energy lists.
            let usage = needsApps ? MemoryApps.usage(of: roots) : [:]
            return (network: includeNetwork ? NetworkCounters.read() : nil,
                    memory: includeMemory ? MemoryFigures.read() : nil,
                    footprints: includeApps ? usage.mapValues(\.footprint) : [:],
                    diskBytes: includeDisk ? usage.mapValues(\.diskBytes) : nil,
                    energy: includeEnergy ? usage.mapValues(\.energy) : nil,
                    interface: includeInterface ? NetworkCounters.activeInterface() : nil)
        }
        guard self.session == session else { return } // closed (or closed and reopened) while reading
        // M26 (P10): unchanged values aren't written back (`@Observable` doesn't compare; see CompanionVitals).
        if let sample = reading.network {
            if let previous, let rate = NetworkRates.rate(from: previous, to: sample) {
                if self.rate != rate { self.rate = rate }
                download.append(rate.download)
                upload.append(rate.upload)
            }
            previous = sample
        }
        if let figures = reading.memory {
            if memory != figures { memory = figures }
            memoryHistory.append(figures.usedFraction)
        }
        if includeInterface {
            if interface != reading.interface { interface = reading.interface }
            if !interfaceKnown { interfaceKnown = true }
        }
        if includeApps { updateApps(running, footprints: reading.footprints) }
        let now = Date()
        if let bytes = reading.diskBytes {
            if let base = diskBaseline {
                let top = Self.top(AppDiskIO.rates(from: base.bytes, to: bytes, seconds: now.timeIntervalSince(base.date)),
                                   running: running, atLeast: Self.minimumBytesPerSecond)
                if diskApps != top { diskApps = top }
            }
            diskBaseline = (now, bytes)
        }
        if let nanojoules = reading.energy {
            if let base = energyBaseline {
                let top = Self.top(AppEnergy.watts(from: base.nanojoules, to: nanojoules,
                                                   seconds: now.timeIntervalSince(base.date)),
                                   running: running, atLeast: Self.minimumWatts)
                if energyApps != top { energyApps = top }
            }
            energyBaseline = (now, nanojoules)
        }
        samples += 1
    }

    /// The top `appLimit` regular apps by rate, like the CPU list: never this app, Finder or the other excluded ones.
    static func top(_ rates: [Int32: Double], running: [RunningAppInfo], atLeast minimum: Double) -> [ResourceApp] {
        let own = getpid()
        return Array(running.compactMap { app -> ResourceApp? in
            guard app.kind == .regular, !app.isTerminated, app.pid != own else { return nil }
            if let id = app.bundleID, MemoryApps.excludedBundleIDs.contains(id) { return nil }
            guard let value = rates[app.pid], value >= minimum else { return nil }
            return ResourceApp(pid: app.pid, name: app.name, bundleID: app.bundleID, value: value)
        }
        .sorted { $0.value != $1.value ? $0.value > $1.value : $0.name < $1.name }
        .prefix(appLimit))
    }

    private func refreshApps() async {
        let session = session
        let running = Self.regularApps()
        let roots = Set(running.map(\.pid))
        let footprints = await runBlocking { MemoryApps.footprints(of: roots) }
        guard self.session == session, loop != nil, showsApps else { return }
        updateApps(running, footprints: footprints)
    }

    static func regularApps() -> [RunningAppInfo] {
        NSWorkspace.shared.runningApplications.lazy
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .map(info)
    }

    private func updateApps(_ running: [RunningAppInfo], footprints: [Int32: UInt64]) {
        let top = MemoryApps.top(running, footprints: footprints, ownBundleID: Bundle.main.bundleIdentifier,
                                 ownPID: getpid(), limit: Self.appLimit)
        let live = Set(running.map(\.pid))
        let states = quitStates.filter { live.contains($0.key) }
        if quitStates != states { quitStates = states }
        if apps != top { apps = top }
        if !appsLoaded { appsLoaded = true }
        icons = icons.filter { live.contains($0.key) }
    }

    static func info(_ app: NSRunningApplication) -> RunningAppInfo {
        let kind: RunningAppInfo.Kind = switch app.activationPolicy {
        case .regular: .regular
        case .accessory: .accessory
        default: .prohibited
        }
        return RunningAppInfo(pid: app.processIdentifier, bundleID: app.bundleIdentifier,
                              name: app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "App",
                              kind: kind, isTerminated: app.isTerminated, launchDate: app.launchDate)
    }

    func icon(for app: MemoryApp) -> NSImage? {
        if let cached = icons[app.pid] { return cached }
        let image = NSRunningApplication(processIdentifier: app.pid)?.icon
        icons[app.pid] = image
        return image
    }

    // MARK: Quit (a click only; never forced)

    /// Asks one app to quit, like choosing Quit from its menu. It can ask to save first, or say no.
    func quit(_ app: MemoryApp) {
#if HOUSEKEEPER_DEV
        guard !isDevelopmentRoot else {
            quitStates[app.pid] = .refused("Quit is turned off under the development root.")
            return
        }
#endif
        guard let running = NSRunningApplication(processIdentifier: app.pid), !running.isTerminated,
              running.bundleIdentifier == app.bundleID, running.activationPolicy == .regular,
              !(running.bundleIdentifier.map(MemoryApps.excludedBundleIDs.contains) ?? false),
              running.processIdentifier != getpid() else {
            quitStates[app.pid] = .refused("It isn't running any more.")
            return
        }
        Self.log.notice("asking \(app.name, privacy: .public) (pid \(app.pid)) to quit on user request")
        guard running.terminate() else {
            quitStates[app.pid] = .refused("macOS didn't pass on the request.")
            return
        }
        quitStates[app.pid] = .asked
        let pid = app.pid
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, self.quitStates[pid] == .asked,
                  NSRunningApplication(processIdentifier: pid)?.isTerminated == false else { return }
            self.quitStates[pid] = .stillOpen
        }
    }

    private func appTerminated(_ pid: Int32?) {
        guard let pid else { return }
        // Both lists (memory and CPU) share the quit states, so the state goes whichever list asked.
        if quitStates[pid] != nil { quitStates[pid] = nil }
        if apps.contains(where: { $0.pid == pid }) { apps.removeAll { $0.pid == pid } }
        if diskApps.contains(where: { $0.pid == pid }) { diskApps.removeAll { $0.pid == pid } }
        if energyApps.contains(where: { $0.pid == pid }) { energyApps.removeAll { $0.pid == pid } }
        vitals.appTerminated(pid)
        // Fill the freed row on the next app refresh (≤ 4.5 s).
    }
}
