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
