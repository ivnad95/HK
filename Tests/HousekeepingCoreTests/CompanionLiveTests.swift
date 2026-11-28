import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Companion live network rates")
struct CompanionNetworkTests {
    let wrap = NetworkRates.counterModulus

    @Test func deltaWithoutWrap() {
        #expect(NetworkRates.delta(from: 100, to: 600, elapsed: 1) == 500)
        #expect(NetworkRates.delta(from: 600, to: 600, elapsed: 1) == 0)
    }

    @Test func deltaAcrossA32BitWrap() {
        #expect(NetworkRates.delta(from: wrap - 100, to: 400, elapsed: 1) == 500)
        #expect(NetworkRates.delta(from: wrap - 1, to: 0, elapsed: 1) == 1)
    }

    @Test func counterResetCountsAsZeroNotASpike() {
        // Going from 100 kB back to 50 B can't be a wrap: that would be ~4.3 GB in one second.
        #expect(NetworkRates.delta(from: 100_000, to: 50, elapsed: 1) == 0)
        // Nor can a forward jump of 4 GB in half a second.
        #expect(NetworkRates.delta(from: 0, to: 4_000_000_000, elapsed: 0.5) == 0)
        // A value above the counter width can't have wrapped.
        #expect(NetworkRates.delta(from: wrap + 5, to: 3, elapsed: 1) == 0)
    }

    @Test func wideCountersUseTheirOwnModulus() {
        #expect(NetworkRates.delta(from: 250, to: 10, elapsed: 1, modulus: 256) == 16)
    }

    @Test func rateSumsInterfacesPerSecond() throws {
        let before = NetworkSample(time: 10, interfaces: [
            InterfaceCounters(name: "en0", received: 1_000, sent: 500),
            InterfaceCounters(name: "en7", received: 0, sent: 0),
        ])
        let after = NetworkSample(time: 12, interfaces: [
            InterfaceCounters(name: "en0", received: 5_000, sent: 1_500),
            InterfaceCounters(name: "en7", received: 2_000, sent: 1_000),
        ])
        let rate = try #require(NetworkRates.rate(from: before, to: after))
        #expect(rate.download == 3_000) // (4000 + 2000) / 2 s
        #expect(rate.upload == 1_000)   // (1000 + 1000) / 2 s
    }

    @Test func rateHandlesAWrapBetweenSamples() throws {
        let before = NetworkSample(time: 0, interfaces: [InterfaceCounters(name: "en0", received: wrap - 1_000, sent: 7)])
        let after = NetworkSample(time: 1.5, interfaces: [InterfaceCounters(name: "en0", received: 2_000, sent: 7)])
        let rate = try #require(NetworkRates.rate(from: before, to: after))
        #expect(rate.download == 2_000) // 3000 bytes / 1.5 s
        #expect(rate.upload == 0)
    }

    @Test func interfaceChangesSetABaselineInsteadOfASpike() throws {
        // Wi-Fi drops, Ethernet appears with a large lifetime counter: only en0's own change counts.
        let before = NetworkSample(time: 0, interfaces: [
            InterfaceCounters(name: "en0", received: 1_000, sent: 1_000),
            InterfaceCounters(name: "en1", received: 9_000, sent: 9_000),
        ])
        let after = NetworkSample(time: 1, interfaces: [
            InterfaceCounters(name: "en0", received: 1_600, sent: 1_100),
            InterfaceCounters(name: "en8", received: 3_000_000_000, sent: 2_000_000_000),
        ])
        let rate = try #require(NetworkRates.rate(from: before, to: after))
        #expect(rate == NetworkRate(download: 600, upload: 100))
        // The next interval counts en8 from its baseline.
        let next = NetworkSample(time: 2, interfaces: [InterfaceCounters(name: "en8", received: 3_000_000_800, sent: 2_000_000_000)])
        #expect(NetworkRates.rate(from: after, to: next) == NetworkRate(download: 800, upload: 0))
    }

    @Test func noElapsedTimeHasNoRate() {
        let sample = NetworkSample(time: 5, interfaces: [InterfaceCounters(name: "en0", received: 1, sent: 1)])
        #expect(NetworkRates.rate(from: sample, to: sample) == nil)
        #expect(NetworkRates.rate(from: sample, to: NetworkSample(time: 4, interfaces: [])) == nil)
    }

    @Test(arguments: [
        ("en0", true, true, false, UInt8(6), true),     // Wi-Fi / Ethernet
        ("en5", true, true, false, UInt8(6), true),     // USB or Thunderbolt Ethernet
        ("en1", false, false, false, UInt8(6), false),  // down
        ("en2", true, false, false, UInt8(6), false),   // up but not running
        ("lo0", true, true, true, UInt8(24), false),    // loopback
        ("utun3", true, true, false, UInt8(1), false),  // VPN tunnel: already counted on the link
        ("awdl0", true, true, false, UInt8(6), false),  // AirDrop peer link
        ("llw0", true, true, false, UInt8(6), false),
        ("anpi0", true, true, false, UInt8(6), false),
        ("ap1", true, true, false, UInt8(6), false),
        ("bridge0", true, true, false, UInt8(209), false),
    ])
    func interfaceFilter(name: String, up: Bool, running: Bool, loopback: Bool, type: UInt8, expected: Bool) {
        var flags: UInt32 = 0
        if up { flags |= UInt32(IFF_UP) }
        if running { flags |= UInt32(IFF_RUNNING) }
        if loopback { flags |= UInt32(IFF_LOOPBACK) }
        #expect(NetworkInterfaceFilter.counts(name: name, flags: flags, type: type) == expected)
    }

    @Test func primaryInterfaceFromNetworkState() {
        #expect(ActiveInterface.primaryName(ipv4: ["PrimaryInterface": "en0"], ipv6: ["PrimaryInterface": "en5"]) == "en0")
        #expect(ActiveInterface.primaryName(ipv4: nil, ipv6: ["PrimaryInterface": "en5"]) == "en5")
        #expect(ActiveInterface.primaryName(ipv4: ["PrimaryInterface": ""], ipv6: nil) == nil)
        #expect(ActiveInterface.primaryName(ipv4: ["Router": "10.0.0.1"], ipv6: nil) == nil)
        #expect(ActiveInterface(bsdName: "en0", displayName: "Wi-Fi").label == "Wi-Fi · en0")
        #expect(ActiveInterface(bsdName: "en9", displayName: nil).label == "en9")
    }

    @Test func historyKeepsTheLastValuesAndCountsSamples() {
        var history = SampleHistory(capacity: 3)
        for value in [1.0, 2, 3, 4] { history.append(value) }
        #expect(history.values == [2, 3, 4])
        #expect(history.sequence == 4)
        #expect(history.peak == 4 && history.latest == 4)
        history.append(-5)
        history.append(.nan)
        #expect(history.values == [4, 0, 0])
        history.removeAll()
        #expect(history.values.isEmpty && history.sequence == 7 && history.peak == 0)
        #expect(SampleHistory(capacity: 0).capacity == 2)
    }

    /// M26 (P9): the Live badge pulses on a material change of speed, not on every sample.
    @Test func liveBadgePulsesOnlyOnMaterialChanges() {
        let idle = NetworkRate(download: 500, upload: 100)
        #expect(idle.differsMaterially(from: nil))
        #expect(!idle.differsMaterially(from: idle))
        #expect(!NetworkRate(download: 1_200, upload: 100).differsMaterially(from: idle))   // under 1 KB/s
        #expect(NetworkRate(download: 1_600, upload: 100).differsMaterially(from: idle))
        let busy = NetworkRate(download: 50_000_000, upload: 2_000_000)
        #expect(!NetworkRate(download: 54_000_000, upload: 2_000_000).differsMaterially(from: busy)) // under a tenth
        #expect(NetworkRate(download: 56_000_000, upload: 2_000_000).differsMaterially(from: busy))
        #expect(NetworkRate(download: 50_000_000, upload: 1_700_000).differsMaterially(from: busy))
    }

    @Test func countersReadOnThisMac() {
        let sample = NetworkCounters.read(time: 42)
        #expect(sample.time == 42)
        #expect(sample.interfaces["lo0"] == nil)
        #expect(sample.interfaces.keys.allSatisfy { !$0.hasPrefix("utun") && !$0.hasPrefix("awdl") })
    }
}

@Suite("Companion live memory")
struct CompanionMemoryTests {
    @Test func figuresFromPageCounts() {
        var counts = VMPageCounts()
        counts.internal = 1_000
        counts.purgeable = 100
        counts.wired = 200
        counts.compressor = 50
        counts.external = 300
        counts.free = 5_000
        let page: UInt64 = 16_384
        let figures = MemoryFigures(counts: counts, pageSize: page, physical: 10_000 * page, swapUsed: 7)
        #expect(figures.app == 900 * page)
        #expect(figures.wired == 200 * page)
        #expect(figures.compressed == 50 * page)
        #expect(figures.cached == 400 * page)
        #expect(figures.used == 1_150 * page)
        #expect(figures.free == (10_000 - 1_150 - 400) * page)
        #expect(figures.usedFraction == 0.115)
        #expect(figures.swapUsed == 7)
    }

    @Test func purgeableAbovePrivateMemoryMeansNoAppMemory() {
        var counts = VMPageCounts()
        counts.internal = 10
        counts.purgeable = 40
        let figures = MemoryFigures(counts: counts, pageSize: 4_096, physical: 1 << 30)
        #expect(figures.app == 0)
        #expect(figures.cached == 40 * 4_096)
    }

    @Test func figuresNeverExceedInstalledMemory() {
        var counts = VMPageCounts()
        counts.internal = .max / 2
        counts.wired = 1_000
        let figures = MemoryFigures(counts: counts, pageSize: 16_384, physical: 8 << 30)
        #expect(figures.used == 8 << 30)
        #expect(figures.free == 0)
        #expect(MemoryFigures(physical: 0, app: 0, wired: 0, compressed: 0, cached: 0).usedFraction == 0)
    }

    @Test func pageCountsMapFromKernelStatistics() {
        var stats = vm_statistics64()
        stats.free_count = 1
        stats.active_count = 2
        stats.inactive_count = 3
        stats.speculative_count = 4
        stats.wire_count = 5
        stats.compressor_page_count = 6
        stats.purgeable_count = 7
        stats.external_page_count = 8
        stats.internal_page_count = 9
        let counts = VMPageCounts(stats)
        #expect([counts.free, counts.active, counts.inactive, counts.speculative, counts.wired, counts.compressor,
                 counts.purgeable, counts.external, counts.internal] == (1...9).map(UInt64.init))
    }

    @Test func readsOnThisMac() throws {
        let figures = try #require(MemoryFigures.read())
        #expect(figures.physical == ProcessInfo.processInfo.physicalMemory)
        #expect(figures.used > 0 && figures.used <= figures.physical)
        #expect(figures.wired > 0)
    }
}

@Suite("Companion top memory apps")
struct CompanionMemoryAppsTests {
    let apps = [
        RunningAppInfo(pid: 10, bundleID: "com.example.editor", name: "Editor", kind: .regular),
        RunningAppInfo(pid: 11, bundleID: "com.apple.finder", name: "Finder", kind: .regular),
        RunningAppInfo(pid: 12, bundleID: "app.housekeeping.mac", name: "Housekeeper", kind: .regular),
        RunningAppInfo(pid: 13, bundleID: "com.example.menu", name: "Menu Tool", kind: .accessory),
        RunningAppInfo(pid: 14, bundleID: "com.example.agent", name: "Agent", kind: .prohibited),
        RunningAppInfo(pid: 15, bundleID: "com.example.browser", name: "Browser", kind: .regular),
        RunningAppInfo(pid: 16, bundleID: "com.example.gone", name: "Gone", kind: .regular, isTerminated: true),
        RunningAppInfo(pid: 17, bundleID: nil, name: "Unbundled", kind: .regular),
        RunningAppInfo(pid: 18, bundleID: "com.example.unreadable", name: "Unreadable", kind: .regular),
        RunningAppInfo(pid: 99, bundleID: nil, name: "Me (dev build)", kind: .regular),
    ]
    let footprints: [Int32: UInt64] = [10: 300, 11: 900, 12: 800, 13: 700, 14: 600, 15: 500, 16: 400, 17: 100, 99: 1_000]

    @Test func onlyRegularAppsAndNeverFinderOrHousekeeper() {
        let top = MemoryApps.top(apps, footprints: footprints, ownBundleID: nil, ownPID: 99, limit: 10)
        #expect(top.map(\.name) == ["Browser", "Editor", "Unbundled"])
        #expect(top.map(\.footprint) == [500, 300, 100])
    }

    @Test func ownBundleIDAndLimitApply() {
        let top = MemoryApps.top(apps, footprints: footprints, ownBundleID: "com.example.browser", ownPID: 99, limit: 1)
        #expect(top.map(\.name) == ["Editor"])
        #expect(MemoryApps.top(apps, footprints: footprints, ownBundleID: nil, ownPID: 99, limit: 0).isEmpty)
    }

    @Test func housekeeperIsExcludedEvenUnderItsInternalBundleID() {
        #expect(MemoryApps.excludedBundleIDs.contains(AppIdentity.defaultBundleID))
        #expect(MemoryApps.excludedBundleIDs.contains("com.apple.finder"))
    }

    @Test func helperProcessesCountTowardsTheirApp() {
        // 100 → 101 → 102 (a browser and its helpers); 200 is a separate app; 300 belongs to launchd only.
        let parents: [Int32: Int32] = [100: 1, 101: 100, 102: 101, 200: 1, 201: 200, 300: 1, 400: 401, 401: 400]
        let own: [Int32: UInt64] = [100: 10, 101: 20, 102: 30, 200: 5, 201: 6, 300: 1_000, 400: 7, 401: 8]
        let totals = MemoryApps.totals(roots: [100, 200], parents: parents, footprints: own)
        #expect(totals == [100: 60, 200: 11]) // 300 and the 400↔401 loop are nobody's
    }

    @Test func footprintOfThisProcessReads() throws {
        let own = try #require(MemoryApps.footprint(pid: getpid()))
        #expect(own > 1_000_000)
        let withHelpers = MemoryApps.footprints(of: [getpid()])
        #expect((withHelpers[getpid()] ?? 0) >= own / 2) // re-read a moment later; same order of size
        #expect(MemoryApps.footprint(pid: 999_999) == nil)
    }
}

@Suite("Companion menu settings")
struct CompanionMenuSettingsTests {
    @Test func networkRowDefaultsOnForOlderSettingsFiles() throws {
        let old = try JSONDecoder().decode(MenuBarSettings.self, from: Data(#"{"showMenuBarExtra":true,"showMemory":false}"#.utf8))
        #expect(old.showNetwork && old.showQuickActions)
        #expect(!old.showMemory)
        let noActions = try JSONDecoder().decode(MenuBarSettings.self, from: Data(#"{"showQuickActions":false}"#.utf8))
        #expect(!noActions.showQuickActions && noActions.showMemory)
        let off = try JSONDecoder().decode(MenuBarSettings.self, from: Data(#"{"showNetwork":false}"#.utf8))
        #expect(!off.showNetwork && off.showFreeSpace)
        var settings = MenuBarSettings()
        settings.showNetwork = false
        let back = try JSONDecoder().decode(MenuBarSettings.self, from: JSONEncoder().encode(settings))
        #expect(back == settings)
    }
}
