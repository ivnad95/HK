import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only timing on the real Mac for the Shortcuts picker list and the Free Space action.
/// Opt-in: `HK_REAL_SCAN=1 swift test --filter IntegrationsRealMac`. Nothing is written, no
/// command runs, and the target checks only resolve paths.
@Suite("IntegrationsRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"), .serialized)
struct IntegrationsRealMacTests {
    func ms(_ duration: Duration) -> String {
        let value = Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
        return String(format: "%.1f ms", value)
    }

    @Test func shortcutsAppListAndTargets() {
        let start = ContinuousClock.now
        let apps = ShortcutAppCatalog(roots: .system).list()
        let listed = ContinuousClock.now - start
        let checkStart = ContinuousClock.now
        let targets = IntegrationTargets(roots: .system).apps(from: apps.map(\.url))
        let checked = ContinuousClock.now - checkStart
        // Every app the picker offers must pass the same check a Finder request gets.
        #expect(targets.refused.isEmpty)
        let full = AppLister(roots: .system).list()
        print("INTEGRATIONS picker: \(apps.count) apps in \(ms(listed)) (locked \(apps.filter { $0.lockReason != nil }.count)); "
              + "target check \(targets.accepted.count) accepted / \(targets.refused.count) refused in \(ms(checked)); "
              + "uninstaller lists \(full.apps.count)")
        #expect(Set(apps.map { PathUtils.realPath($0.id) ?? $0.id }) == Set(full.apps.map { PathUtils.realPath($0.id) ?? $0.id }))
    }

    @Test func freeSpaceAndFolderTargets() throws {
        let start = ContinuousClock.now
        let report = try #require(FreeSpaceReport.read(roots: .system))
        let elapsed = ContinuousClock.now - start
        print("INTEGRATIONS free space in \(ms(elapsed)): \(report.summary)")
        let targets = IntegrationTargets(roots: .system)
        #expect((try? targets.folder(from: [Roots.system.home]).get()) != nil)
        #expect((try? targets.folder(from: [URL(fileURLWithPath: "/System/Applications/Calculator.app")]).get()) == nil)
        let safari = targets.apps(from: [URL(fileURLWithPath: "/Applications/Safari.app")])
        print("INTEGRATIONS /Applications/Safari.app → \(safari.accepted.isEmpty ? "refused: \(safari.refused.map(\.description))" : "accepted")")
    }
}
