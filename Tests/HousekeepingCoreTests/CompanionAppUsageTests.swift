import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Companion per-app disk and energy rates")
struct CompanionAppUsageTests {
    @Test func diskRatesAreBytesPerSecondAndDropMissingOrBackwardApps() {
        let rates = AppDiskIO.rates(from: [10: 1_000, 11: 500, 12: 900, 14: 100],
                                    to: [10: 4_000, 11: 500, 13: 1, 14: 50], seconds: 1.5)
        #expect(rates[10] == 2_000) // 3 000 bytes over 1.5 s
        #expect(rates[11] == 0)
        #expect(rates[12] == nil && rates[13] == nil) // missing from one reading
        #expect(rates[14] == nil) // went backwards (pid reused)
    }

    @Test func energyWattsFromNanojoules() {
        let watts = AppEnergy.watts(from: [10: 0, 11: 5_000, 12: 9], to: [10: 1_200_000_000, 11: 4_000, 13: 2], seconds: 1.5)
        #expect(watts[10] == 0.8) // 1.2 J over 1.5 s
        #expect(watts[11] == nil && watts[12] == nil && watts[13] == nil)
    }

    @Test func zeroOrNegativeSecondsGiveNothing() {
        #expect(AppDiskIO.rates(from: [1: 0], to: [1: 10], seconds: 0).isEmpty)
        #expect(AppEnergy.watts(from: [1: 0], to: [1: 10], seconds: -1).isEmpty)
    }

    @Test func diskBytesSumReadsAndWrites() {
        var usage = rusage_info_v4()
        usage.ri_diskio_bytesread = 300
        usage.ri_diskio_byteswritten = 700
        usage.ri_billed_energy = 42
        #expect(AppDiskIO.bytes(usage) == 1_000)
        #expect(AppEnergy.nanojoules(usage) == 42)
    }
}

@Suite("Companion process walk")
struct CompanionProcessWalkTests {
    /// The walk reads a process's resource usage only for the processes that belong to an app's tree, so the
    /// figures have to be exactly the ones the totals would have counted.
    @Test func onlyTheProcessesUnderAnAppAreRead() {
        let parents: [Int32: Int32] = [100: 1, 101: 100, 102: 101, 200: 1, 201: 200, 300: 1]
        let roots: Set<Int32> = [100, 200]
        let read = Set(MemoryApps.belongingToRoots(roots: roots, parents: parents))
        #expect(read == [100, 101, 102, 200, 201])
        #expect(!read.contains(300)) // nothing under a root: its usage was never needed
    }

    @Test func theProcessesReadAreTheOnesTheTotalsCount() {
        let parents: [Int32: Int32] = [100: 1, 101: 100, 102: 101, 200: 1, 300: 1, 400: 300]
        let roots: Set<Int32> = [100]
        let read = Set(MemoryApps.belongingToRoots(roots: roots, parents: parents))
        let footprints = Dictionary(uniqueKeysWithValues: parents.keys.map { ($0, UInt64($0)) })
        let totals = MemoryApps.totals(roots: roots, parents: parents, footprints: footprints)
        // Only the root's tree counts; the read set and the counted set are the same processes.
        #expect(Set(totals.keys) == [100])
        #expect(totals[100] == UInt64(100 + 101 + 102))
        #expect(read == [100, 101, 102])
    }

    @Test func aParentLoopEndsInsteadOfHanging() {
        let parents: [Int32: Int32] = [10: 11, 11: 10]
        #expect(MemoryApps.belongingToRoots(roots: [100], parents: parents).isEmpty)
    }

    /// On this Mac: reading only the processes under an app's tree has to give the same figures as reading
    /// every process and then dropping the ones that belong to no app.
    @Test func readingOnlyAppTreesCountsExactlyTheSameFigures() throws {
        let parents = Self.parentsOfThisUser()
        let roots = Set(parents.keys.filter { parents[$0] == 1 })
        try #require(!roots.isEmpty)
        var every: [Int32: UInt64] = [:]
        for pid in parents.keys {
            if let usage = MemoryApps.usage(pid: pid) { every[pid] = usage.ri_phys_footprint }
        }
        let read = Set(MemoryApps.belongingToRoots(roots: roots, parents: parents))
        let scoped = every.filter { read.contains($0.key) }
        let counted = MemoryApps.totals(roots: roots, parents: parents, footprints: every)
        let countedScoped = MemoryApps.totals(roots: roots, parents: parents, footprints: scoped)
        #expect(counted == countedScoped)
        #expect(!counted.isEmpty)
    }

    /// Every process the user owns, with its parent — the map the walk builds.
    static func parentsOfThisUser() -> [Int32: Int32] {
        var parents: [Int32: Int32] = [:]
        for pid in MemoryApps.allPIDs() where pid > 1 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else { continue }
            parents[pid] = Int32(bitPattern: info.pbi_ppid)
        }
        return parents
    }

    /// How long the walk takes when it reads every process and when it reads only the app trees.
    @Test(.enabled(if: CompanionBenchTests.bench)) func walkTimingEveryProcessAgainstAppTrees() {
        let clock = ContinuousClock()
        let rounds = 20
        let roots = Set(Self.parentsOfThisUser().filter { $0.value == 1 }.keys)
        let every = clock.measure {
            for _ in 0..<rounds { _ = MemoryApps.usage(of: Set(MemoryApps.allPIDs())) }
        }
        let scoped = clock.measure {
            for _ in 0..<rounds { _ = MemoryApps.usage(of: roots) }
        }
        print("HK_BENCH walk: every process \(CompanionBenchTests.millis(every, rounds)) ms"
              + " → app trees only \(CompanionBenchTests.millis(scoped, rounds)) ms"
              + " (\(MemoryApps.allPIDs().count) pids, \(roots.count) top-level)")
    }
}
