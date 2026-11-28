import Foundation
import Testing
@testable import HousekeepingCore

/// M26 P20 bench: what one Uninstaller body cost before (a localized sort plus three vendor groupings and seven
/// facet filters per evaluation) against the cached form (built once per input change). The derivations are the
/// ones in `UninstallerListing` (the app module isn't importable here), copied verbatim.
/// `HK_BENCH=1 swift test --filter UninstallerListingBench`.
@Suite("UninstallerListingBench", .enabled(if: ProcessInfo.processInfo.environment["HK_BENCH"] == "1"))
struct UninstallerListingBenchTests {
    static let appCount = 300
    static let bodies = 100

    static func apps() -> [AppRecord] {
        let root = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let vendors = ["Apple", "Adobe", "Microsoft", "Google", "JetBrains", "Panic", "Omni", "Rogue Amoeba"]
        return (0..<appCount).map { n in
            let vendor = vendors[n % vendors.count]
            let status: SigningInfo.Status = n % 13 == 0 ? .unsigned : n % 17 == 0 ? .adHoc : .developer
            return AppRecord(url: root.appendingPathComponent("App \(n * 7919 % 1000).app"), allowedRoot: root,
                             name: "App \(n * 7919 % 1000)", bundleID: "com.\(vendor.lowercased()).app\(n)",
                             isAppStore: n % 4 == 0, copyright: "© \(vendor)",
                             signing: SigningInfo(status: status, teamID: "T\(n % 8)", vendorName: vendor),
                             allocatedSize: Int64(n * 1_000_003), lastUsed: n % 3 == 0 ? nil : Date(), dateAdded: Date())
        }
    }

    struct Vendor { let id: String; let name: String; let count: Int }

    static func vendors(of apps: [AppRecord]) -> [Vendor] {
        let grouped = Dictionary(grouping: apps, by: \.vendorKey)
        let vendors = grouped.map { key, apps in Vendor(id: key, name: apps[0].vendorDisplayName, count: apps.count) }
        return vendors.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func visibleApps(_ apps: [AppRecord], search: String) -> [AppRecord] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let filtered = apps.filter { app in
            query.isEmpty || app.name.localizedCaseInsensitiveContains(query)
                || (app.bundleID?.localizedCaseInsensitiveContains(query) ?? false)
                || app.vendorDisplayName.localizedCaseInsensitiveContains(query)
        }
        return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The seven facet filters of the facet column (`apps(in:)` for each fixed facet, and Unused in the subtitle).
    static func facetCounts(_ apps: [AppRecord], selection: Set<String>) -> Int {
        apps.count + apps.filter { $0.isUnused() }.count * 2 + apps.filter(\.signing.isSuspicious).count
            + apps.filter { selection.contains($0.id) }.count + apps.filter(\.isAppStore).count + apps.filter { !$0.isAppStore }.count
    }

    @Test func bodies() {
        let apps = Self.apps()
        let selection = Set(apps.prefix(20).map(\.id))
        var sink = 0
        let clock = ContinuousClock()
        let before = clock.measure {
            for _ in 0..<Self.bodies {
                sink &+= Self.visibleApps(apps, search: "").count
                sink &+= Self.vendors(of: apps).count * 2 + Self.vendors(of: apps).count // facet list ×2, title ×1
                sink &+= Self.facetCounts(apps, selection: selection)
            }
        }
        var cachedVisible: [AppRecord]?
        var cachedVendors: [Vendor]?
        var cachedCounts: Int?
        let after = clock.measure {
            for _ in 0..<Self.bodies {
                if cachedVisible == nil { cachedVisible = Self.visibleApps(apps, search: "") }
                if cachedVendors == nil { cachedVendors = Self.vendors(of: apps) }
                if cachedCounts == nil { cachedCounts = Self.facetCounts(apps, selection: selection) }
                sink &+= (cachedVisible?.count ?? 0) + (cachedVendors?.count ?? 0) * 3 + (cachedCounts ?? 0)
            }
        }
        let sortOnly = clock.measure { for _ in 0..<Self.bodies { sink &+= Self.visibleApps(apps, search: "").count } }
        let vendorsOnly = clock.measure { for _ in 0..<Self.bodies { sink &+= Self.vendors(of: apps).count } }
        func micros(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e12 + Double(d.components.seconds) * 1e6 }
        let n = Double(Self.bodies)
        print("""
            [HK_BENCH P20] \(Self.appCount) apps, \(Self.bodies) bodies: before \(micros(before) / n) µs/body, \
            after \(micros(after) / n) µs/body (one visibleApps \(micros(sortOnly) / n) µs, one vendors \(micros(vendorsOnly) / n) µs) sink=\(sink)
            """)
        #expect(after < before)
    }
}
