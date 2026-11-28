import Foundation

/// M18 Developer Junk: what Xcode, the Simulator and package managers recreate on their own.
extension CleanupSources {
    static let xcode = (id: "com.apple.dt.Xcode", name: "Xcode")
    static let simulator = (id: "com.apple.iphonesimulator", name: "Simulator")

    /// DerivedData (and M21 XcodeBuildMCP's), one item per project. Ticked when the project is gone or wasn't built
    /// for `CleanupSettings.buildDataDays` (30 unless changed).
    static func xcodeBuildData(_ ctx: CleanupContext) -> CategoryResult {
        ctx.merge([derivedData(ctx), xcodeBuildMCPData(ctx)], info: CleanupCatalog.xcodeBuildData)
    }

    static func derivedData(_ ctx: CleanupContext) -> CategoryResult {
        var result = ctx.childItems(of: ctx.roots.home("Library/Developer/Xcode/DerivedData"), info: CleanupCatalog.xcodeBuildData,
                                    permission: .fullDiskAccess) { entry in
            guard entry.isDirectory, !entry.isSymlink else { return nil }
            var traits = ItemTraits(ownerBundleID: xcode.id, ownerName: xcode.name,
                                    staleAfter: ctx.options.settings.buildDataStale)
            guard let plist = readPlist(entry.url.appendingPathComponent("info.plist")),
                  let workspace = plist["WorkspacePath"] as? String, workspace.hasPrefix("/") else {
                traits.title = entry.name // shared folders such as ModuleCache.noindex
                return traits
            }
            traits.title = (workspace as NSString).lastPathComponent
            traits.lastUsed = plist["LastAccessedDate"] as? Date
            traits.project = workspace
            // A project on a disconnected drive may come back, so only the age rule applies there.
            if !workspace.hasPrefix("/Volumes/"), ctx.isMissing(workspace) {
                traits.staleAfter = nil
                traits.risk = .safe
                traits.detail = "Project no longer exists"
            }
            return traits
        }
        for index in result.items.indices {
            result.items[index].rebuildHint = "Xcode rebuilds on next build"
        }
        return result
    }

    /// Per system version, for every platform Xcode supports. Ticked when unused for `deviceSupportDays` (90 unless changed).
    static func deviceSupport(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.deviceSupport
        let parts = ["iOS", "iPadOS", "watchOS", "tvOS", "visionOS", "xrOS", "macOS"].map { platform in
            ctx.childItems(of: ctx.roots.home("Library/Developer/Xcode/\(platform) DeviceSupport"), info: info,
                           permission: .fullDiskAccess) { entry in
                guard entry.isDirectory, !entry.isSymlink else { return nil }
                return ItemTraits(title: "\(platform) \(entry.name)", ownerBundleID: xcode.id, ownerName: xcode.name,
                                  staleAfter: ctx.options.settings.deviceSupportStale)
            }
        }
        return ctx.merge(parts, info: info)
    }

    /// Simulator caches (dyld per runtime build), preview caches, and M24b's device parts (`SimulatorSources.swift`).
    static func simulatorCaches(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.simulatorCaches
        let simulatorPart = ctx.childItems(of: ctx.roots.home("\(coreSimulator)/Caches"), info: info,
                                           permission: .fullDiskAccess) { entry in
            guard entry.name != "dyld" else { return nil } // one item per runtime build instead
            return ItemTraits(title: "Simulator · \(entry.name)", ownerBundleID: simulator.id, ownerName: simulator.name)
        }
        let previewPart = ctx.childItems(of: ctx.roots.home("Library/Developer/Xcode/UserData/Previews"), info: info,
                                         permission: .fullDiskAccess) { entry in
            ItemTraits(title: "Previews · \(entry.name)", ownerBundleID: xcode.id, ownerName: xcode.name)
        }
        return ctx.merge([simulatorPart, previewPart, simulatorDyldCaches(ctx, info: info),
                          unavailableSimulators(ctx, info: info), simulatorClones(ctx, info: info)], info: info)
    }

    /// Each `.xcarchive` inside the dated folders. Never ticked.
    static func xcodeArchives(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.xcodeArchives
        let root = ctx.roots.home("Library/Developer/Xcode/Archives")
        let days: [ListedEntry]
        switch ctx.list(root) {
        case .missing: return CategoryResult(info: info)
        case .denied: return CategoryResult(info: info, needsPermission: .fullDiskAccess)
        case .failed(let message): return CategoryResult(info: info, note: message)
        case .listed(let entries): days = entries.filter { $0.isDirectory && !$0.isSymlink }
        }
        var candidates: [Candidate] = []
        for day in days {
            guard case .listed(let archives) = ctx.list(day.url) else { continue }
            for archive in archives where archive.isDirectory && !archive.isSymlink && archive.name.hasSuffix(".xcarchive") {
                let plist = readPlist(archive.url.appendingPathComponent("Info.plist"))
                let name = plist?["Name"] as? String ?? archive.url.deletingPathExtension().lastPathComponent
                let version = (plist?["ApplicationProperties"] as? [String: Any])?["CFBundleShortVersionString"] as? String
                let created = plist?["CreationDate"] as? Date
                candidates.append(Candidate(
                    url: archive.url, allowedRoot: root, isDirectory: true, modified: archive.modified,
                    traits: ItemTraits(title: version.map { "\(name) \($0)" } ?? name,
                                       detail: created.map { "Archived " + $0.formatted(date: .abbreviated, time: .omitted) },
                                       ownerBundleID: xcode.id, ownerName: xcode.name, risk: .review,
                                       lastUsed: created)))
            }
        }
        return ctx.measure(candidates, info: info, dropEmpty: true)
    }

    static func packageCaches(_ ctx: CleanupContext) -> CategoryResult {
        ctx.ruleItems(CleanupRules.packageCaches, info: CleanupCatalog.packageCaches)
    }

    /// Bounded and link-free (`BoundedPlist`, M24b review).
    static func readPlist(_ url: URL) -> [String: Any]? { BoundedPlist.read(url.path) }
}
