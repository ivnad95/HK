import Foundation

/// One read-only function per Cleanup category.
enum CleanupSources {
    static func userCaches(_ ctx: CleanupContext) -> CategoryResult {
        ctx.childItems(of: ctx.roots.home("Library/Caches"), info: CleanupCatalog.userCaches,
                       permission: .fullDiskAccess) { entry in
            // Package Caches (M18) and Tool Caches (M24b) report these, so nothing is counted twice.
            let name = entry.name.lowercased()
            guard !CleanupRules.claimedCacheNames.contains(name) else { return nil }
            let owner = ctx.owner(of: entry.name)
            // M24b: a vendor folder several apps share is held back for whichever of them is open, else reviewed.
            if CleanupRules.sharedCacheVendors.contains(name) {
                let open = ctx.openOwner(ofChildren: entry)
                return ItemTraits(detail: open == nil ? CleanupRules.sharedCacheNote : nil,
                                  ownerBundleID: open?.id, ownerName: open?.name, risk: .review)
            }
            if CleanupRules.dataCacheNames.contains(name) {
                return ItemTraits(detail: CleanupRules.dataCacheNote, ownerBundleID: owner.id, ownerName: owner.name,
                                  risk: .review)
            }
            let isSystem = owner.name == AppIndex.macOSOwner
                || (owner.id?.lowercased().hasPrefix("com.apple.") ?? false)
                || name.hasPrefix("com.apple.")
            let safe = !isSystem || CleanupRules.safeAppleCacheNames.contains(name)
            return ItemTraits(ownerBundleID: owner.id, ownerName: owner.name, risk: safe ? .safe : .review)
        }
    }

    static func systemCaches(_ ctx: CleanupContext) -> CategoryResult {
        ctx.childItems(of: ctx.roots.path("/Library/Caches"), info: CleanupCatalog.systemCaches(privileged: ctx.privileged),
                       permission: .administrator) { entry in
            let owner = ctx.owner(of: entry.name)
            return ItemTraits(ownerBundleID: owner.id, ownerName: owner.name, risk: .review, canTrash: ctx.privileged)
        }
    }

    static func userLogs(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.userLogs
        let logs = ctx.childItems(of: ctx.roots.home("Library/Logs"), info: info, permission: .fullDiskAccess) { entry in
            let owner = ctx.owner(of: entry.name)
            return ItemTraits(ownerBundleID: owner.id, ownerName: owner.name, risk: .safe)
        }
        return ctx.merge([logs, appSupportLogs(ctx)], info: info)
    }

    /// M24b: logs and Crashpad queues apps keep beside their data (ideas from cleanzo and machkit, both MIT): one
    /// level of Application Support, plus the browsers' nested folders. Ticked only for a known app, and held back
    /// while it runs: Crashpad makes its queue folders at launch and loses the next report if one is moved.
    static func appSupportLogs(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.userLogs
        let support = ctx.roots.home("Library/Application Support")
        guard case .listed(let apps) = ctx.list(support) else { return CategoryResult(info: info) }
        let skip = CleanupRules.aiAppFolders.union(WebCaches.browserFolders) // AI Clutter and the browser pass own these
        let fromApps = apps.filter { $0.isDirectory && !$0.isSymlink && !skip.contains($0.name) }.flatMap { app -> [Candidate] in
            let owner = ctx.owner(of: app.name)
            return logCandidates(ctx, app: app.url, ownerID: owner.id, ownerName: owner.name ?? app.name)
        }
        let fromBrowsers = WebCaches.browsers.flatMap { browser -> [Candidate] in
            guard let root = WebCaches.folder(ctx, under: support, path: browser.folder) else { return [] }
            return logCandidates(ctx, app: root.url, ownerID: browser.bundleID,
                                 ownerName: ctx.apps.app(bundleID: browser.bundleID)?.name ?? browser.name)
        }
        var result = ctx.measure(fromApps + fromBrowsers, info: info, dropEmpty: true)
        result.items = result.items.filter {
            !$0.url.path.contains("/Crashpad/") || $0.logicalSize >= CleanupRules.crashpadMinimumBytes
        }
        return result
    }

    /// `logs`/`Logs` and each Crashpad queue folder of one app; `settings.dat` and the app's own data are never listed.
    static func logCandidates(_ ctx: CleanupContext, app: URL, ownerID: String?, ownerName: String) -> [Candidate] {
        guard case .listed(let entries) = ctx.list(app) else { return [] }
        let folders = entries.filter { $0.isDirectory && !$0.isSymlink }
        let candidate = { (entry: ListedEntry, title: String, detail: String?, safe: Bool) in
            Candidate(url: entry.url, allowedRoot: app, isDirectory: true, modified: entry.modified,
                      traits: ItemTraits(title: title, detail: detail, ownerBundleID: ownerID, ownerName: ownerName,
                                         risk: ownerID == nil || !safe ? .review : .safe))
        }
        // M24b review: the name alone proves nothing; the folder is ticked only when everything in it reads as a log.
        let logs = folders.filter { CleanupRules.appLogFolders.contains($0.name.lowercased()) }.map { folder in
            let onlyLogs = { if case .listed(let inside) = ctx.list(folder.url) { return holdsOnlyLogs(inside) }; return false }()
            return candidate(folder, "\(ownerName) · \(folder.name)", onlyLogs ? nil : "Holds more than log files", onlyLogs)
        }
        guard let crashpad = folders.first(where: { $0.name == "Crashpad" }),
              case .listed(let queues) = ctx.list(crashpad.url) else { return logs }
        return logs + queues.filter { $0.isDirectory && !$0.isSymlink && CleanupRules.crashpadQueues.contains($0.name) }
            .map { candidate($0, "\(ownerName) · Crashpad \($0.name)", "Crash reports kept by the app", true) }
    }

    /// Every file reads as a log: `.log` anywhere in the name (rotations like `app.log.1`), or a text, JSON-lines or
    /// compressed archive extension. Sub-folders don't count either way; an empty folder isn't ticked.
    static func holdsOnlyLogs(_ entries: [ListedEntry]) -> Bool {
        let files = entries.filter { !$0.isDirectory }
        guard !files.isEmpty else { return false }
        return files.allSatisfy { isLogName($0.name.lowercased()) }
    }

    static func isLogName(_ name: String) -> Bool {
        name.contains(".log") || ["txt", "jsonl", "ndjson", "gz", "old", "zip", "bz2", "xz"].contains((name as NSString).pathExtension)
    }

    static func systemLogs(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.systemLogs(privileged: ctx.privileged)
        let parts = ["/Library/Logs", "/private/var/log"].map { path in
            ctx.childItems(of: ctx.roots.path(path), info: info, permission: .administrator) { entry in
                let owner = ctx.owner(of: entry.name)
                return ItemTraits(ownerBundleID: owner.id, ownerName: owner.name, risk: .review, canTrash: ctx.privileged)
            }
        }
        return ctx.merge(parts, info: info)
    }

    /// Plists in ~/Library/Preferences (and ByHost) that fail to parse.
    static func brokenPreferences(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.brokenPreferences
        let folders = [ctx.roots.home("Library/Preferences"), ctx.roots.home("Library/Preferences/ByHost")]
        let parts = folders.map { folder in
            // M26 (P8): ~600 plists parse in parallel first (0.65 s sequential on this Mac); the listing then
            // only looks each name up.
            let broken = brokenPlistDetails(in: folder, ctx: ctx)
            return ctx.childItems(of: folder, info: info, permission: .fullDiskAccess, dropEmpty: false) { entry in
                guard let detail = broken[entry.name] else { return nil }
                let owner = ctx.owner(of: entry.name)
                let isSystem = entry.name.hasPrefix("com.apple.") || entry.name.hasPrefix(".GlobalPreferences")
                return ItemTraits(detail: detail, ownerBundleID: owner.id, ownerName: owner.name,
                                  risk: isSystem ? .review : .safe)
            }
        }
        return ctx.merge(parts, info: info)
    }

    /// Name → detail for every plist in `folder` that doesn't decode to a dictionary; unreadable ≠ broken.
    static func brokenPlistDetails(in folder: URL, ctx: CleanupContext) -> [String: String] {
        guard case .listed(let entries) = ctx.list(folder) else { return [:] }
        let plists = entries.filter { !$0.isDirectory && !$0.isSymlink && $0.name.hasSuffix(".plist") }
        let broken = BrokenPlists()
        DispatchQueue.concurrentPerform(iterations: plists.count) { index in
            let entry = plists[index]
            guard let data = try? Data(contentsOf: entry.url) else { return }
            // Preferences must decode to a dictionary; anything else is unusable to the app.
            if (try? PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any] { return }
            broken.add(entry.name, detail: data.isEmpty ? "Empty file" : "Can't be read")
        }
        return broken.details
    }

    private final class BrokenPlists: @unchecked Sendable {
        private let lock = NSLock()
        private var byName: [String: String] = [:]
        func add(_ name: String, detail: String) { lock.withLock { byName[name] = detail } }
        var details: [String: String] { lock.withLock { byName } }
    }

    /// launchd plists whose program is missing (or that can't be parsed at all).
    static func brokenLaunchItems(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.brokenLaunchItems
        let folders: [(URL, Bool, PermissionNeed)] = [
            (ctx.roots.home("Library/LaunchAgents"), true, .fullDiskAccess),
            (ctx.roots.path("/Library/LaunchAgents"), false, .administrator),
            (ctx.roots.path("/Library/LaunchDaemons"), false, .administrator),
        ]
        let parts = folders.map { folder, userOwned, permission in
            ctx.childItems(of: folder, info: info, permission: permission, dropEmpty: false) { entry in
                guard !entry.isDirectory, entry.name.hasSuffix(".plist"),
                      let data = try? Data(contentsOf: entry.url) else { return nil }
                let owner = ctx.owner(of: entry.name)
                guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                    return ItemTraits(detail: "Can't be read", ownerBundleID: owner.id, ownerName: owner.name,
                                      risk: .review, canTrash: userOwned)
                }
                let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
                guard let program, program.hasPrefix("/"), ctx.isMissing(program) else { return nil }
                // Only a program that lived inside a removed app is clearly abandoned. Scripts, package-manager
                // links and external disks may come back, so those are left for the user to review.
                let onExternalDisk = program.hasPrefix("/Volumes/")
                let insideRemovedApp = program.contains(".app/") && !onExternalDisk
                return ItemTraits(title: (plist["Label"] as? String) ?? entry.name,
                                  detail: "Missing: \(program)" + (onExternalDisk ? " (on a disk that may be disconnected)" : ""),
                                  ownerBundleID: owner.id, ownerName: owner.name,
                                  risk: insideRemovedApp ? .safe : .review, canTrash: userOwned)
            }
        }
        return ctx.merge(parts, info: info)
    }

    static func documentVersions(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.documentVersions
        // On a sealed-system Mac the store exists only on the Data volume.
        let candidates: [URL] = [
            ctx.roots.path("/System/Volumes/Data/.DocumentRevisions-V100"),
            ctx.roots.path("/.DocumentRevisions-V100"),
        ]
        let store: URL = candidates.first(where: { PathUtils.lstatError($0.path) == 0 }) ?? candidates[1]
        let total = FileWalker(progress: ctx.progress).measure(store)
        if total.rootError == ENOENT { return CategoryResult(info: info) }
        if PathUtils.isPermissionError(total.rootError) {
            return CategoryResult(info: info, needsPermission: .administrator,
                                  note: "Managed by macOS; its size can only be read with administrator rights.")
        }
        let item = ScanItem(url: store, allowedRoot: ctx.roots.root, title: "Version store",
                            allocatedSize: total.allocated, logicalSize: total.logical, category: info.id,
                            ownerName: AppIndex.macOSOwner, risk: .review, isDirectory: true, canTrash: false)
        return CategoryResult(info: info, items: total.allocated > 0 ? [item] : [], unreadableCount: total.unreadable)
    }

    static func deletedUsers(_ ctx: CleanupContext) -> CategoryResult {
        ctx.childItems(of: ctx.roots.path("/Users/Deleted Users"), info: CleanupCatalog.deletedUsers,
                       permission: .administrator) { _ in ItemTraits(risk: .review, canTrash: false) }
    }

    /// Per-account sums of every `Attachments` folder inside ~/Library/Mail/V*/<account>.
    static func mailAttachments(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.mailAttachments
        let mailRoot = ctx.roots.home("Library/Mail")
        let versions: [ListedEntry]
        switch ctx.list(mailRoot) {
        case .missing: return CategoryResult(info: info)
        case .denied: return CategoryResult(info: info, needsPermission: .fullDiskAccess)
        case .failed(let message): return CategoryResult(info: info, note: message)
        case .listed(let entries): versions = entries.filter { $0.isDirectory && $0.name.hasPrefix("V") }
        }
        var candidates: [Candidate] = []
        var denied = false
        for version in versions {
            switch ctx.list(version.url) {
            case .listed(let accounts):
                for account in accounts where account.isDirectory && account.name != "MailData" {
                    candidates.append(Candidate(url: account.url, allowedRoot: mailRoot, isDirectory: true,
                                                modified: account.modified,
                                                traits: ItemTraits(title: "Mail account …\(account.name.suffix(6))",
                                                                   detail: "Attachments only",
                                                                   ownerBundleID: "com.apple.mail", ownerName: "Mail",
                                                                   risk: .review, canTrash: false)))
                }
            case .denied: denied = true
            default: break
            }
        }
        let kept = candidates.filter { !ctx.isIgnored($0.url, owner: nil) }
        var walker = FileWalker(progress: ctx.progress)
        walker.countOnlyBelowMatches = true
        walker.directoryFilter = { name, _ in name == "Attachments" ? .descendCounting : .descend }
        let totals = walker.measure(kept.map(\.url))
        let items = zip(kept, totals).compactMap { candidate, total -> ScanItem? in
            guard total.allocated > 0 else { return nil }
            return ScanItem(url: candidate.url, allowedRoot: candidate.allowedRoot, title: candidate.traits.title,
                            detail: "\(total.files) attachment files", allocatedSize: total.allocated,
                            logicalSize: total.logical, category: info.id, ownerBundleID: "com.apple.mail",
                            ownerName: "Mail", risk: .review, lastUsed: candidate.modified, isDirectory: true,
                            canTrash: false)
        }
        return CategoryResult(info: info, items: items.sorted { $0.allocatedSize > $1.allocatedSize },
                              needsPermission: denied ? .fullDiskAccess : nil,
                              unreadableCount: totals.reduce(0) { $0 + $1.unreadable })
    }

    static func mailDownloads(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.mailDownloads
        let folders = [ctx.roots.home("Library/Containers/com.apple.mail/Data/Library/Mail Downloads"),
                       ctx.roots.home("Library/Mail Downloads")]
        let parts = folders.map { folder in
            ctx.childItems(of: folder, info: info, permission: .fullDiskAccess) { _ in
                ItemTraits(ownerBundleID: "com.apple.mail", ownerName: "Mail", risk: .review)
            }
        }
        return ctx.merge(parts, info: info)
    }

    /// One item per Trash bin: ~/.Trash and /Volumes/*/.Trashes/<uid>. List-only (no permanent delete).
    static func trashBins(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.trashBins
        var candidates = [Candidate(url: ctx.roots.home(".Trash"), allowedRoot: ctx.roots.home, isDirectory: true,
                                    modified: nil, traits: ItemTraits(title: "Home \(TrashWording.name)", risk: .review, canTrash: false))]
        if case .listed(let volumes) = ctx.list(ctx.roots.path("/Volumes")) {
            for volume in volumes where volume.isDirectory && !volume.isSymlink {
                let bin = volume.url.appendingPathComponent(".Trashes/\(getuid())")
                candidates.append(Candidate(url: bin, allowedRoot: volume.url, isDirectory: true, modified: nil,
                                            traits: ItemTraits(title: "\(TrashWording.name) on \(volume.name)", risk: .review, canTrash: false)))
            }
        }
        var homeDenied = false
        if case .denied = ctx.list(candidates[0].url) { homeDenied = true }
        var result = ctx.measure(candidates, info: info, dropEmpty: true)
        if homeDenied { result.needsPermission = .fullDiskAccess }
        return result
    }

    static func iosBackups(_ ctx: CleanupContext) -> CategoryResult {
        ctx.childItems(of: ctx.roots.home("Library/Application Support/MobileSync/Backup"),
                       info: CleanupCatalog.iosBackups, permission: .fullDiskAccess) { entry in
            guard entry.isDirectory else { return nil }
            let plistURL = entry.url.appendingPathComponent("Info.plist")
            let plist = (try? Data(contentsOf: plistURL))
                .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
            let device = plist?["Device Name"] as? String ?? "Device backup"
            let date = (plist?["Last Backup Date"] as? Date).map {
                "Last backed up " + $0.formatted(date: .abbreviated, time: .omitted)
            }
            return ItemTraits(title: device, detail: date, ownerName: "Finder", risk: .review)
        }
    }

    static func aiModels(_ ctx: CleanupContext) -> CategoryResult {
        ctx.ruleItems(CleanupRules.models, info: CleanupCatalog.aiModels)
    }

    /// Chrome-engine caches of known AI apps, plus their logs.
    static func aiAppCaches(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.aiAppCaches
        let web = WebCaches.result(ctx, info: info) { CleanupRules.aiAppFolders.contains($0) }
        return ctx.merge([web, ctx.ruleItems(CleanupRules.aiAppExtras, info: info)], info: info)
    }

    static func deviceUpdates(_ ctx: CleanupContext) -> CategoryResult {
        ctx.ruleItems(CleanupRules.deviceUpdates, info: CleanupCatalog.deviceUpdates)
    }

    /// M24b
    static func toolCaches(_ ctx: CleanupContext) -> CategoryResult {
        ctx.ruleItems(CleanupRules.toolCaches, info: CleanupCatalog.toolCaches)
    }
}

extension CleanupContext {
    /// M24b: the first child of a shared vendor folder whose app is open, so the folder is held back for it.
    func openOwner(ofChildren folder: ListedEntry) -> (id: String, name: String?)? {
        guard case .listed(let children) = list(folder.url) else { return nil }
        for child in children {
            if let found = childOwner(child.name), options.isOpen(found.id) { return found }
        }
        return nil
    }

    /// A child is named after a bundle ID, after a browser's product folder (`Chrome`), or after a product with a
    /// version on the end (`IntelliJIdea2025.2`, matched to "IntelliJ IDEA" without its spaces).
    func childOwner(_ name: String) -> (id: String, name: String?)? {
        let known = owner(of: name)
        if let id = known.id { return (id, known.name) }
        if let browser = WebCaches.browsers.first(where: { $0.folder.split(separator: "/").last == Substring(name) }) {
            return (browser.bundleID, apps.app(bundleID: browser.bundleID)?.name ?? browser.name)
        }
        let product = String(name.lowercased().reversed().drop { $0.isNumber || $0 == "." }.reversed())
        guard !product.isEmpty else { return nil }
        return apps.apps.first { $0.name.lowercased().filter { !$0.isWhitespace } == product }.map { ($0.bundleID, $0.name) }
    }
}
