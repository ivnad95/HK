import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only probe of the real Mac: `HK_REAL_SCAN=1 swift test --filter FullDiskAccessRealMac`.
/// From Terminal the result reflects Terminal's own Full Disk Access, not the app's.
@Suite("FullDiskAccessRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct FullDiskAccessRealMacTests {
    @Test func probeTiming() {
        let clock = ContinuousClock()
        var report: FullDiskAccessReport?
        let elapsed = clock.measure { report = FullDiskAccess.check(.system) }
        guard let report else { return }
        print("FDA probe: \(report.status) in \(elapsed)")
        for probe in report.probes { print("  \(probe.url.path): \(probe.outcome)") }
        #expect(elapsed < .milliseconds(200))
    }
}
