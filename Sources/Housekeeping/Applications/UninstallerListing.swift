import HousekeepingCore

extension UninstallerModel {
    struct Vendor: Identifiable {
        let id: String
        let name: String
        let count: Int
    }
}

/// M26 P20: the uninstaller's derived lists (visible apps, vendors, facet counts), each rebuilt only when its inputs
/// change instead of on every body. The model keys them on an app-list version plus search, facet and sort.
struct UninstallerListing {
    struct Key: Equatable {
        let apps: Int
        let search: String
        let facet: UninstallerModel.Facet
        let sort: UninstallerModel.SortKey
    }

    private var visible: (key: Key, apps: [AppRecord])?
    private var vendors: (version: Int, vendors: [UninstallerModel.Vendor])?
    private var counts: (version: Int, counts: [UninstallerModel.Facet: Int])?

    mutating func visibleApps(_ key: Key, _ build: () -> [AppRecord]) -> [AppRecord] {
        if let visible, visible.key == key { return visible.apps }
        let apps = build()
        visible = (key, apps)
        return apps
    }

    mutating func vendors(version: Int, _ build: () -> [UninstallerModel.Vendor]) -> [UninstallerModel.Vendor] {
        if let vendors, vendors.version == version { return vendors.vendors }
        let built = build()
        vendors = (version, built)
        return built
    }

    mutating func count(of facet: UninstallerModel.Facet, version: Int, _ build: () -> Int) -> Int {
        if let counts, counts.version == version, let count = counts.counts[facet] { return count }
        var known = counts?.version == version ? counts?.counts ?? [:] : [:]
        let count = build()
        known[facet] = count
        counts = (version, known)
        return count
    }

    /// Vendors by number of apps, then name.
    static func vendors(of apps: [AppRecord]) -> [UninstallerModel.Vendor] {
        let grouped = Dictionary(grouping: apps, by: \.vendorKey)
        let vendors = grouped.map { key, apps in UninstallerModel.Vendor(id: key, name: apps[0].vendorDisplayName, count: apps.count) }
        return vendors.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// The facet's apps after search and sort.
    static func visibleApps(_ apps: [AppRecord], search: String, sort: UninstallerModel.SortKey) -> [AppRecord] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let filtered = apps.filter { app in
            query.isEmpty || app.name.localizedCaseInsensitiveContains(query)
                || (app.bundleID?.localizedCaseInsensitiveContains(query) ?? false)
                || app.vendorDisplayName.localizedCaseInsensitiveContains(query)
        }
        switch sort {
        case .name: return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: return filtered.sorted { $0.allocatedSize > $1.allocatedSize }
        case .lastOpened: return filtered.sorted { ($0.lastActivity ?? .distantPast) < ($1.lastActivity ?? .distantPast) }
        }
    }
}
