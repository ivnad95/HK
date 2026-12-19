import Darwin
import Foundation

/// Finds everything that belongs to an installed app (SPEC §2.5), by bundle ID and app name
/// across the `~/Library` sub-folders, plus launchd jobs, the Dock tile and package receipts.
/// Read-only. The Library is listed once per finder; each lookup filters and measures.
public final class ComponentFinder: Sendable {
    public let roots: Roots
    let index: AppIndex
    let snapshot: LibrarySnapshot
    let receipts: PackageReceipts?
    let pathGuard: PathGuard

    /// Blocking (lists the Library once); create it off the main thread.
    public init(roots: Roots, runner: (any CommandRunning)?, pathGuard: PathGuard? = nil, index: AppIndex? = nil) {
        self.roots = roots
        self.index = index ?? AppIndex.scan(roots, deep: true)
        snapshot = LibrarySnapshot.read(roots)
        receipts = runner.map { PackageReceipts(runner: $0) }
        self.pathGuard = pathGuard ?? PathGuard(roots: roots)
    }

    /// Library folders that couldn't be read (Full Disk Access).
    public var deniedFolders: [URL] { snapshot.folders.filter(\.denied).map(\.url) }

    /// Everything that belongs to `app`, measured, plus package receipts.
    public func components(for app: AppRecord) async -> [AppComponent] {
        let found = await runBlocking { [self] in measure(discover(app)) }
        return found + (await receiptComponents(for: app))
    }

    /// Fast part of a lookup: what belongs to the app, without sizes (`isMeasured == false`).
    /// Blocking: it filters the Library listing taken when the finder was made, plus one `lstat` per vendor folder
    /// and name (`vendorProbes`).
    public func discover(_ app: AppRecord) -> [AppComponent] {
        var components = [AppComponent(
            kind: .binaries, url: app.url, allowedRoot: app.allowedRoot, title: app.url.lastPathComponent,
            detail: app.lockReason ?? DisplayPath.of(app.url, roots: roots), allocatedSize: app.allocatedSize,
            match: .bundle, canTrash: app.canUninstall, risk: .safe)]
        if isInDock(app) {
            components.append(AppComponent(
                kind: .dockIcon, url: nil, allowedRoot: nil, title: "Kept in the Dock",
                detail: "HouseKeeper never edits the Dock. Drag the icon out of the Dock after uninstalling.",
                match: .dock, canTrash: false, risk: .review))
        }
        var seen = Set<String>()
        for folder in snapshot.folders {
            for entry in folder.entries {
                guard let hit = matches(entry, in: folder, app: app), seen.insert(entry.url.path).inserted else { continue }
                let system = folder.location.isSystem
                let kind = folder.location.kind
                var detail = DisplayPath.of(entry.url, roots: roots)
                if system { detail += " · needs administrator rights, listed only" }
                if kind == .launchAgents && !system { detail += " · stops at your next login" }
                if hit.risk == .review && hit.kind == .name { detail += " · matched by name" }
                if let note = hit.note { detail += " · \(note)" }
                if let owner = folder.containerIDs[entry.name] { detail += " · container of \(owner)" }
                var component = AppComponent(
                    kind: kind, url: entry.url, allowedRoot: folder.url, title: entry.name, detail: detail,
                    match: hit.kind, canTrash: !system && pathGuard.allows(entry.url, within: folder.url), risk: hit.risk)
                component.isMeasured = false
                components.append(component)
            }
        }
        return components + vendorProbes(app, skipping: seen)
    }

    /// Exact-leaf probes one level below vendor folders in Application Support (`Google/Chrome`, `Microsoft/Teams`):
    /// one `lstat` per vendor folder and name, never a listing (a chat app's folder can hold millions of entries),
    /// no hit on a folder that can't be entered, and the vendor folder itself is never offered. Review only, since
    /// the vendor's other apps share the folder. M24b; idea from WonderBox (MIT) and AppWipe (MIT).
    func vendorProbes(_ app: AppRecord, skipping matched: Set<String>) -> [AppComponent] {
        let names = app.matchNames.filter { $0.count >= 3 && !ComponentMatcher.sharedFolderNames.contains($0.lowercased()) }
        // M24b review: a plist name is untrusted (no path separators, no "..") and only the app's own IDs are probed.
        let own = [app.bundleID, app.bundleID.flatMap(ComponentMatcher.strippingTeamIDPrefix)].compactMap { $0 }
        let leaves = (names + own).filter { !$0.contains("/") && $0 != ".." && $0 != "." }
        let supportFolders = snapshot.folders.filter { $0.location.rule == .bundleIDOrName && $0.location.kind == .supportingFiles }
        return supportFolders.flatMap { folder in
            folder.entries.filter { $0.isDirectory && !$0.isSymlink && !matched.contains($0.url.path) }.flatMap { vendor in
                leaves.compactMap { probe(vendor: vendor, leaf: $0, in: folder) }
            }
        }
    }

    func probe(vendor: ListedEntry, leaf: String, in folder: LibrarySnapshot.Folder) -> AppComponent? {
        let url = vendor.url.appendingPathComponent(leaf)
        guard Self.isFileOrFolder(url.path) else { return nil }
        let system = folder.location.isSystem
        let detail = DisplayPath.of(url, roots: roots) + (system ? " · needs administrator rights, listed only" : "")
            + " · inside \(vendor.name), shared with other \(vendor.name) apps"
        var component = AppComponent(kind: .supportingFiles, url: url, allowedRoot: folder.url, title: leaf, detail: detail,
                                     match: .name, canTrash: !system && pathGuard.allows(url, within: folder.url), risk: .review)
        component.isMeasured = false
        return component
    }

    /// A file or folder (not a symlink) is at `path`. A parent that can't be entered (EACCES) is no hit.
    static func isFileOrFolder(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return [S_IFDIR, S_IFREG].contains(info.st_mode & S_IFMT)
    }

    /// Fills in sizes with one parallel walk. Blocking.
    public func measure(_ components: [AppComponent]) -> [AppComponent] {
        let pending = components.indices.filter { !components[$0].isMeasured && components[$0].url != nil }
        var walker = FileWalker()
        walker.measuresSharing = true
        let totals = walker.measure(pending.map { components[$0].url! })
        var measured = components
        for (index, total) in zip(pending, totals) {
            measured[index].allocatedSize = total.allocated
            measured[index].sharedSize = min(total.shared, total.allocated)
            measured[index].isMeasured = true
            if PathUtils.isPermissionError(total.rootError) || total.unreadable > 0 {
                measured[index].detail = (measured[index].detail ?? "") + " · some contents need Full Disk Access"
            }
        }
        return measured
    }

    /// Installer receipts for the app (read-only `pkgutil` queries through the runner).
    public func receiptComponents(for app: AppRecord) async -> [AppComponent] {
        guard let receipts else { return [] }
        var found: [AppComponent] = []
        for id in await receipts.receipts(bundleID: app.bundleID, appPath: app.url.path) {
            let count = await receipts.fileCount(id)
            found.append(AppComponent(
                kind: .receipts, url: nil, allowedRoot: nil, title: id,
                detail: (count.map { "Lists \($0) installed paths · " } ?? "") + "forgetting it needs administrator rights",
                match: .receipt, canTrash: false, risk: .review, packageID: id))
        }
        return found
    }

    /// Warms the `pkgutil --pkgs` cache so the first expanded app doesn't wait for it.
    public func prefetchReceipts() async {
        _ = await receipts?.allPackageIDs()
    }

    /// How an entry was tied to the app, and (when it is only reviewed) why.
    struct Match {
        let kind: ComponentMatch
        let risk: Risk
        var note: String? = nil
    }

    /// Whether `entry` belongs to `app`, and how sure that is.
    func matches(_ entry: ListedEntry, in folder: LibrarySnapshot.Folder, app: AppRecord) -> Match? {
        let rule = folder.location.rule
        let identifier = folder.identifier(for: entry)
        switch rule {
        case .bundleID, .bundleIDOrName, .byHost, .groupPrefixed:
            if let hit = identifierMatch(identifier, app: app) { return hit }
            if rule == .groupPrefixed, let group = groupMatch(identifier, app: app) { return group }
        case .launchJobs:
            if let job = folder.jobs[entry.url.path], let hit = launchJobMatch(job, fileIdentifier: identifier, app: app) {
                return hit
            }
        case .diagnostics:
            break
        }
        switch rule {
        case .bundleIDOrName:
            if entry.isDirectory, ComponentMatcher.nameMatches(entry.name, names: app.matchNames),
               !ownedByAnotherApp(entry.name, app: app) {
                return Match(kind: .name, risk: .review)
            }
        case .diagnostics:
            if let executable = app.executableName, !entry.isDirectory,
               ComponentMatcher.isDiagnosticReport(entry.name, executable: executable) {
                return Match(kind: .name, risk: .safe)
            }
        default:
            break
        }
        return nil
    }

    /// The entry is named after one of the app's identifiers (its bundle ID, a helper's ID, a privileged helper's
    /// label) or a dotted child of one. An identifier another installed app also declares is shared data (review);
    /// a name a more specific installed app owns isn't ours.
    func identifierMatch(_ identifier: String, app: AppRecord) -> Match? {
        guard let owner = app.identifiers.first(where: { ComponentMatcher.belongs(identifier, to: $0) }) else { return nil }
        if let other = index.otherClaimant(of: owner, excluding: app.bundleID) {
            return Match(kind: .bundleID, risk: .review, note: "shared with \(other.name)")
        }
        return ownedByAnotherApp(identifier, app: app) ? nil : Match(kind: .bundleID, risk: .safe)
    }

    /// Group containers and shared script folders. A group the signature names is certain unless another installed
    /// app declares it too (then it's shared data); `group.<id>` / `<TeamID>.<id>` for the app's own ID is the
    /// known shape; any other folder prefixed with the app's Team ID is only "same developer".
    /// M24b; idea from AppWipe (MIT) and WonderBox (MIT).
    func groupMatch(_ identifier: String, app: AppRecord) -> Match? {
        if app.signing.applicationGroups.contains(where: { $0.caseInsensitiveCompare(identifier) == .orderedSame }) {
            guard let other = index.otherClaimant(of: identifier, excluding: app.bundleID) else {
                return Match(kind: .bundleID, risk: .safe)
            }
            return Match(kind: .bundleID, risk: .review, note: "shared with \(other.name)")
        }
        let teamID = app.signing.teamID
        if let bundleID = app.bundleID, let rest = ComponentMatcher.strippingGroupPrefix(identifier, teamID: teamID),
           ComponentMatcher.belongs(rest, to: bundleID) {
            // Group data can be shared with other apps of the same developer.
            return Match(kind: .bundleID, risk: .review)
        }
        if let teamID, !teamID.isEmpty, identifier.hasPrefix(teamID + ".") {
            // M24b review: another installed app of the same developer may own this one (its signature names it, or
            // the rest of the name is its ID); then it isn't ours at all, not even for review.
            let rest = String(identifier.dropFirst(teamID.count + 1))
            guard index.otherClaimant(of: identifier, excluding: app.bundleID) == nil, !ownedByAnotherApp(rest, app: app) else {
                return nil
            }
            return Match(kind: .bundleID, risk: .review, note: "same developer")
        }
        return nil
    }

    /// A more specific installed app claims this name (`com.vendor.app.pro` vs `com.vendor.app`,
    /// or a folder called "Notes" when Apple's Notes is installed and this is "Notes Plus").
    func ownedByAnotherApp(_ name: String, app: AppRecord) -> Bool {
        guard let owner = index.owner(forFolderName: name), owner.name != AppIndex.macOSOwner else { return false }
        if let bundleID = app.bundleID { return owner.bundleID.caseInsensitiveCompare(bundleID) != .orderedSame }
        return PathUtils.normalize(index.app(bundleID: owner.bundleID)?.url.path ?? "") != PathUtils.normalize(app.url.path)
    }

    /// Named after one of the app's identifiers (file name or `Label`), associated with one, or run from the bundle.
    /// A job named after an identifier another installed app also declares is shared (review); a job a more specific
    /// installed app owns isn't ours (M24b review: the same two checks as `identifierMatch`). A job whose program
    /// runs from inside this bundle is certain.
    func launchJobMatch(_ job: LaunchJob, fileIdentifier: String, app: AppRecord) -> Match? {
        if let identifier = launchJobIdentifier(job, fileIdentifier: fileIdentifier, app: app) {
            if let other = index.otherClaimant(of: identifier, excluding: app.bundleID) {
                return Match(kind: .program, risk: .review, note: "shared with \(other.name)")
            }
            if ownedByAnotherApp(fileIdentifier, app: app) || job.label.map({ ownedByAnotherApp($0, app: app) }) == true {
                return nil
            }
            return Match(kind: .program, risk: .safe)
        }
        guard let program = job.program, program.hasPrefix("/") else { return nil }
        let bundlePath = PathUtils.normalize(app.url.path)
        let inside = [program, roots.mapped(program).path].contains { PathUtils.isStrictlyInside(PathUtils.normalize($0), bundlePath) }
        return inside ? Match(kind: .program, risk: .safe) : nil
    }

    /// The app identifier the job is named after, labelled with or associated with, if any.
    func launchJobIdentifier(_ job: LaunchJob, fileIdentifier: String, app: AppRecord) -> String? {
        app.identifiers.first { identifier in
            ComponentMatcher.belongs(fileIdentifier, to: identifier)
                || job.label.map { ComponentMatcher.belongs($0, to: identifier) } == true
                || job.associatedBundleIDs.contains { $0.caseInsensitiveCompare(identifier) == .orderedSame }
        }
    }

    func isInDock(_ app: AppRecord) -> Bool {
        let path = PathUtils.normalize(app.url.path)
        return snapshot.dock.contains { tile in
            if let id = tile.bundleID, let bundleID = app.bundleID, id.caseInsensitiveCompare(bundleID) == .orderedSame { return true }
            guard let tilePath = tile.path else { return false }
            return tilePath == path || roots.mapped(tilePath).path == path
        }
    }
}

/// Path display shared by Core-produced detail text (the app shows `~` for the home folder).
enum DisplayPath {
    static func of(_ url: URL, roots: Roots) -> String {
        let home = roots.home.path
        return url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
    }
}
