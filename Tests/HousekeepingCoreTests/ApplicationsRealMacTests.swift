import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only timing on the real Mac against SPEC §2.5 budgets (listing ≤ 3 s for 300 apps,
/// component lookup ≤ 300 ms per app). Opt-in: `HK_REAL_SCAN=1 swift test --filter ApplicationsRealMac`.
/// Only read-only commands run (`pkgutil --pkgs/--file-info/--files`, `hdiutil info`).
@Suite("ApplicationsRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"), .serialized)
struct ApplicationsRealMacTests {
    func ms(_ duration: Duration) -> String {
        let value = Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
        return String(format: "%.0f ms", value)
    }

    @Test func listingTiming() {
        for sizing in [AppLister.Sizing.spotlightThenWalk, .walk] {
            var lister = AppLister(roots: .system)
            lister.sizing = sizing
            let start = ContinuousClock.now
            let listing = lister.list()
            let elapsed = ContinuousClock.now - start
            let total = listing.apps.reduce(Int64(0)) { $0 + $1.allocatedSize }
            let suspicious = listing.apps.filter(\.signing.isSuspicious).count
            let store = listing.apps.filter(\.isAppStore).count
            let unused = listing.apps.filter { $0.isUnused() }.count
            let vendors = Set(listing.apps.map(\.vendorKey)).count
            print("APPS listing (\(sizing)): \(listing.apps.count) apps in \(ms(elapsed)), "
                  + "\(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)), store \(store), "
                  + "suspicious \(suspicious), unused \(unused), vendors \(vendors), feeds \(listing.apps.filter { $0.sparkleFeed != nil }.count), "
                  + "locked \(listing.apps.filter { !$0.canUninstall }.count), unreadable folders \(listing.unreadableFolders.count)")
        }
    }

    @Test func spotlightSizesMatchWalk() {
        let lister = AppLister(roots: .system)
        let apps = lister.list().apps
        let walked = FileWalker().measure(apps.map(\.url))
        var worst: (String, Double) = ("", 0)
        for (app, total) in zip(apps, walked) where total.allocated > 0 {
            let ratio = Double(app.allocatedSize) / Double(total.allocated)
            if abs(1 - ratio) > abs(1 - worst.1) || worst.0.isEmpty { worst = (app.name, ratio) }
        }
        print("APPS spotlight/walk size ratio, worst: \(worst.0) \(String(format: "%.3f", worst.1))")
    }

    @Test func componentLookupTiming() async {
        let apps = AppLister(roots: .system).list().apps
        let start = ContinuousClock.now
        let finder = ComponentFinder(roots: .system, runner: ProcessCommandRunner())
        await finder.prefetchReceipts()
        let setup = ContinuousClock.now - start
        var discovery = (total: Duration.zero, slowest: Duration.zero, name: "")
        var full = (total: Duration.zero, slowest: Duration.zero, name: "")
        var counts = 0
        for app in apps {
            var begin = ContinuousClock.now
            let found = finder.discover(app)
            let discovered = ContinuousClock.now - begin
            discovery.total += discovered
            if discovered > discovery.slowest { discovery = (discovery.total, discovered, app.name) }
            begin = ContinuousClock.now
            let components = await finder.components(for: app)
            let measured = ContinuousClock.now - begin
            full.total += measured
            if measured > full.slowest { full = (full.total, measured, app.name) }
            counts += components.count
            #expect(found.count + components.filter { $0.kind == .receipts }.count == components.count)
        }
        let count = max(apps.count, 1)
        print("APPS component lookup: setup (Library listing + pkgutil --pkgs) \(ms(setup)), \(apps.count) apps, \(counts) components")
        print("APPS   discovery: average \(ms(discovery.total / count)), slowest \(discovery.name) \(ms(discovery.slowest))")
        print("APPS   with sizes + receipts: average \(ms(full.total / count)), slowest \(full.name) \(ms(full.slowest)), "
              + "denied folders \(finder.deniedFolders.count)")
    }

    @Test func leftoversTiming() async {
        let start = ContinuousClock.now
        let result = await LeftoversScanner(roots: .system, runner: ProcessCommandRunner(),
                                            isInstalledElsewhere: { LaunchServicesLookup.isInstalled(bundleID: $0) }).scan()
        let elapsed = ContinuousClock.now - start
        print("APPS leftovers scan: \(ms(elapsed))")
        for category in result.categories {
            print("  \(category.id): \(category.items.count) items, "
                  + ByteCountFormatter.string(fromByteCount: category.totalSize, countStyle: .file)
                  + (category.needsPermission.map { " needs \($0)" } ?? ""))
        }
    }
}
