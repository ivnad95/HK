import Darwin
import Foundation

/// M18: web caches of Chrome-engine (Electron) apps in ~/Library/Application Support. A folder counts only when two
/// checks agree: the app folder is a Chrome-engine profile, and the cache folder has Chrome's on-disk format. A folder
/// that's merely named "cache" (say, a voice app's saved prompts) never qualifies.
enum WebCaches {
    /// Cache folder name (exact case) → entries inside it that show Chrome's format; any one is enough.
    static let formats: [String: Set<String>] = [
        "Cache": ["Cache_Data", "index"],
        "Code Cache": ["js", "wasm"],
        "GPUCache": ["index"],
        "DawnCache": ["index"],
        "DawnGraphiteCache": ["index"],
        "DawnWebGPUCache": ["index"],
        "GraphiteDawnCache": ["index"],
        "GrShaderCache": ["index"],
        "ShaderCache": ["index"],
        // M24b: a browser's shared GPU cache, and the two Service Worker caches inside a profile (idea from machkit, MIT).
        "GPUPersistentCache": ["GPUCache"],
        "ScriptCache": ["index-dir"],
    ]
    /// VS Code-family compiled-script cache: one folder per app version, named by a 40-character commit hash.
    static let versionedCache = "CachedData"
    /// Files that mark a Chrome-engine profile folder.
    static let profileMarkers: Set<String> = ["Network Persistent State", "Local State"]
    /// M24b: Chromium browsers keep `Local State` and their caches at a root, and each profile (a folder holding
    /// `Preferences`) one level down. Folder relative to Application Support → bundle ID and a fallback name.
    /// Ideas from machkit, cleanzo, LittleClean and mac-cleanup-go (all MIT).
    static let browsers: [(folder: String, bundleID: String, name: String)] = [
        ("Google/Chrome", CleanupRules.chromeID, "Google Chrome"),
        ("Microsoft Edge", "com.microsoft.edgemac", "Microsoft Edge"),
        ("BraveSoftware/Brave-Browser", "com.brave.Browser", "Brave"),
        ("Arc/User Data", "company.thebrowser.Browser", "Arc"),
        ("Vivaldi", "com.vivaldi.Vivaldi", "Vivaldi"),
        ("Chromium", "org.chromium.Chromium", "Chromium"),
    ]
    /// Top-level Application Support folders the browser pass owns; the app pass skips them.
    static let browserFolders: Set<String> = Set(browsers.map { String($0.folder.split(separator: "/")[0]) })

    /// Measured web caches of the app folders `includeApp` accepts (by folder name).
    static func result(_ ctx: CleanupContext, info: CategoryInfo, includeApp: (String) -> Bool) -> CategoryResult {
        let support = ctx.roots.home("Library/Application Support")
        switch ctx.list(support) {
        case .missing: return CategoryResult(info: info)
        case .denied: return CategoryResult(info: info, needsPermission: .fullDiskAccess)
        case .failed(let message): return CategoryResult(info: info, note: message)
        case .listed(let apps):
            let found = apps.filter { $0.isDirectory && !$0.isSymlink && includeApp($0.name) }
                .flatMap { candidates(ctx, app: $0) }
            return ctx.measure(found, info: info, dropEmpty: true)
        }
    }

    /// The app folder itself and each of its Electron partitions are checked as profiles.
    static func candidates(_ ctx: CleanupContext, app: ListedEntry) -> [Candidate] {
        var profiles: [(url: URL, label: String?)] = [(app.url, nil)]
        if case .listed(let partitions) = ctx.list(app.url.appendingPathComponent("Partitions")) {
            profiles += partitions.filter { $0.isDirectory && !$0.isSymlink }.map { ($0.url, "Partition \($0.name)") }
        }
        let owner = ctx.owner(of: app.name)
        return profiles.flatMap { profile -> [Candidate] in
            guard case .listed(let entries) = ctx.list(profile.url), isProfile(ctx, entries) else { return [] }
            return cacheCandidates(ctx, in: entries, label: profile.label, root: app.url,
                                   owner: (owner.id, owner.name ?? app.name))
        }
    }

    /// M24b: each browser's root (when it holds `Local State`) and every profile folder inside it. The path guard's
    /// root is the browser folder; a profile folder itself is never a candidate, only the cache folders inside.
    static func browserCandidates(_ ctx: CleanupContext, support: URL) -> [Candidate] {
        browsers.flatMap { browser -> [Candidate] in
            guard let root = folder(ctx, under: support, path: browser.folder),
                  case .listed(let entries) = ctx.list(root.url) else { return [] }
            let owner = (id: browser.bundleID as String?, name: ctx.apps.app(bundleID: browser.bundleID)?.name ?? browser.name)
            let atRoot = isProfile(ctx, entries) ? cacheCandidates(ctx, in: entries, label: nil, root: root.url, owner: owner) : []
            let inProfiles = entries.filter { $0.isDirectory && !$0.isSymlink }.flatMap { profile -> [Candidate] in
                guard case .listed(let inner) = ctx.list(profile.url),
                      inner.contains(where: { !$0.isDirectory && $0.name == "Preferences" }) else { return [] }
                return cacheCandidates(ctx, in: inner, label: "Profile \(profile.name)", root: root.url, owner: owner)
            }
            return atRoot + inProfiles
        }
    }

    /// Follows `path` below `base` one real folder at a time; a link anywhere on the way ends the search.
    static func folder(_ ctx: CleanupContext, under base: URL, path: String) -> ListedEntry? {
        var found: ListedEntry?
        for name in path.split(separator: "/") {
            guard case .listed(let entries) = ctx.list(found?.url ?? base),
                  let next = entries.first(where: { $0.name == name && $0.isDirectory && !$0.isSymlink }) else { return nil }
            found = next
        }
        return found
    }

    /// Cache folders in Chrome's format among a profile's entries, plus the two inside its `Service Worker` folder.
    static func cacheCandidates(_ ctx: CleanupContext, in entries: [ListedEntry], label: String?, root: URL,
                                owner: (id: String?, name: String)) -> [Candidate] {
        let serviceWorker = entries.first { $0.isDirectory && !$0.isSymlink && $0.name == "Service Worker" }
        let inner: [ListedEntry]
        if let serviceWorker, case .listed(let listed) = ctx.list(serviceWorker.url) { inner = listed } else { inner = [] }
        return (entries + inner).filter { $0.isDirectory && !$0.isSymlink && hasCacheFormat(ctx, $0) }.map { entry in
            Candidate(url: entry.url, allowedRoot: root, isDirectory: true, modified: entry.modified,
                      traits: ItemTraits(title: "\(owner.name) · \(entry.name)", detail: label,
                                         ownerBundleID: owner.id, ownerName: owner.name, risk: .safe))
        }
    }

    static func isProfile(_ ctx: CleanupContext, _ entries: [ListedEntry]) -> Bool {
        if entries.contains(where: { !$0.isDirectory && profileMarkers.contains($0.name) }) { return true }
        guard let network = entries.first(where: { $0.isDirectory && !$0.isSymlink && $0.name == "Network" }),
              case .listed(let inner) = ctx.list(network.url) else { return false }
        return inner.contains { !$0.isDirectory && $0.name == "Network Persistent State" }
    }

    static func hasCacheFormat(_ ctx: CleanupContext, _ entry: ListedEntry) -> Bool {
        if entry.name == versionedCache {
            guard case .listed(let versions) = ctx.list(entry.url) else { return false }
            return versions.contains { $0.isDirectory && isCommitHash($0.name) }
        }
        guard let markers = formats[entry.name], case .listed(let inner) = ctx.list(entry.url) else { return false }
        return inner.contains { markers.contains($0.name) }
    }

    static func isCommitHash(_ name: String) -> Bool {
        name.utf8.count == 40 && name.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

extension CleanupSources {
    /// Chrome-engine caches of every app except the AI apps (those are AI Clutter), and M24b the browsers' own.
    static func appWebCaches(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.appWebCaches
        let apps = WebCaches.result(ctx, info: info) {
            !CleanupRules.aiAppFolders.contains($0) && !WebCaches.browserFolders.contains($0)
        }
        let support = ctx.roots.home("Library/Application Support")
        let browsers = ctx.measure(WebCaches.browserCandidates(ctx, support: support), info: info, dropEmpty: true)
        return ctx.merge([apps, browsers], info: info)
    }

    /// Caches inside sandboxed apps' containers. Only read with Full Disk Access: without it, macOS asks the user
    /// about every other app's container, so the category says what's needed and reads nothing.
    static func containerCaches(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.containerCaches
        let places: [(base: URL, caches: String, isGroup: Bool)] = [
            (ctx.roots.home("Library/Containers"), "Data/Library/Caches", false),
            (ctx.roots.home("Library/Group Containers"), "Library/Caches", true),
        ]
        let present = places.filter { PathUtils.lstatError($0.base.path) == 0 }
        guard !present.isEmpty else { return CategoryResult(info: info) }
        guard ctx.options.fullDiskAccess else {
            return CategoryResult(info: info, needsPermission: .fullDiskAccess,
                                  note: "Not checked: other apps' containers need Full Disk Access.")
        }
        var candidates: [Candidate] = []
        var denied = false
        for place in present {
            guard case .listed(let containers) = ctx.list(place.base) else { denied = true; continue }
            for container in containers where container.isDirectory && !container.isSymlink {
                let caches = container.url.appendingPathComponent(place.caches)
                switch ctx.list(caches) {
                case .listed(let children):
                    let key = place.isGroup ? groupOwnerKey(container.name) : containerIdentifier(container)
                    let owner = ctx.owner(of: key)
                    // The identifier just read (not the UUID folder name), so an open app the index doesn't know
                    // (an iOS app, or one outside /Applications) still holds its caches back.
                    let bundleID = owner.id ?? (place.isGroup ? nil : key)
                    let isApple = key.lowercased().hasPrefix("com.apple.") || owner.name == AppIndex.macOSOwner
                    for child in children {
                        candidates.append(Candidate(
                            url: child.url, allowedRoot: caches, isDirectory: child.isDirectory, modified: child.modified,
                            traits: ItemTraits(ownerBundleID: bundleID, ownerName: owner.name ?? key,
                                               risk: isApple ? .review : .safe)))
                    }
                case .denied: denied = true
                default: continue
                }
            }
        }
        var result = ctx.measure(candidates, info: info, dropEmpty: true)
        if denied { result.needsPermission = .fullDiskAccess }
        return result
    }

    /// A container's bundle ID: its folder name, or for a UUID-named folder the identifier in macOS's own metadata file.
    /// Without it an open app's caches couldn't be held back. M19; idea from WonderBox (MIT). Shared with the
    /// uninstaller since M24b (`ContainerMetadata`).
    static func containerIdentifier(_ container: ListedEntry) -> String {
        ContainerMetadata.identifier(of: container)
    }

    /// `group.com.vendor.app` → `com.vendor.app`; `ABCDE12345.com.vendor` (team ID first) → `com.vendor`.
    static func groupOwnerKey(_ name: String) -> String {
        var key = Substring(name)
        if key.hasPrefix("group.") { key = key.dropFirst(6) }
        let parts = key.split(separator: ".", maxSplits: 1)
        if parts.count == 2, parts[0].count == 10,
           parts[0].allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) {
            key = parts[1]
        }
        return String(key)
    }
}
