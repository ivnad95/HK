import Foundation

/// A folder the walk found with no direct content of its own: only child folders, or nothing at all (`.DS_Store`
/// aside, Finder recreates it). A folder with a file, any other hidden entry, a placeholder, a package, a mount
/// point, a symlink, an excluded or unreadable child is never recorded. Whether it is empty depends on its children.
struct FolderFacts: Sendable {
    let path: String
    /// Child folders the walk went into; the folder is empty when every one of them is.
    let childDirectories: Int
    /// Seconds since 1970: when the folder was created or last gained or lost an entry.
    let modified: Int
}

/// M24b: Empty Folders and Zero-byte Files, a tidy-up lens. Nothing frees space; nothing is preselected.
/// Idea from czkawka's empty_folder and empty_files tools (MIT, Rafał Mikrut): emptiness is resolved bottom-up
/// after the walk and only the top-most empty folders are kept. See THIRD_PARTY_NOTICES.md.
enum EmptyFolders {
    /// Folders changed more recently than this are left alone: apps create folders they are about to fill.
    static let minimumAge: TimeInterval = 7 * 86_400

    /// The top-most empty folders at least `minimumAge` old, by path. `root` (the target) is never one.
    static func topMost(_ folders: [FolderFacts], root: String, now: Date) -> [FolderFacts] {
        var emptyChildren: [String: Int] = [:]
        var empty = Set<String>()
        // M24b review: a folder's own date doesn't move when a grandchild is emptied, so the youngest change
        // anywhere in the nest is what the age rule sees.
        var youngest: [String: Int] = [:]
        // Deepest first: a child's path is always longer than its parent's. A child that was queued but never
        // walked (unreadable, or the scan was cancelled) is missing here and keeps its parent non-empty.
        for facts in folders.sorted(by: { $0.path.utf8.count > $1.path.utf8.count })
        where facts.path != root && facts.childDirectories == emptyChildren[facts.path, default: 0] {
            empty.insert(facts.path)
            let parentPath = parent(of: facts.path)
            let nestYoungest = max(facts.modified, youngest[facts.path, default: 0])
            youngest[facts.path] = nestYoungest
            youngest[parentPath] = max(youngest[parentPath, default: 0], nestYoungest)
            emptyChildren[parentPath, default: 0] += 1
        }
        return folders.filter { facts in
            empty.contains(facts.path) && !empty.contains(parent(of: facts.path))
                && now.timeIntervalSince1970 - TimeInterval(youngest[facts.path, default: facts.modified]) >= minimumAge
        }
        .sorted { $0.path < $1.path }
    }

    private static func parent(of path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// Both review lists. Nothing under `~/Library` (iCloud Drive's Mobile Documents included) or inside a code
    /// project, where an empty folder or a zero-byte file is often something a tool relies on.
    static func categories(_ inventory: ClutterInventory, context: ClutterContext, needsPermission: PermissionNeed?,
                           now: Date = Date()) -> [CategoryResult] {
        let repositories = Set(inventory.repositories)
        // One set lookup per ancestor (as `KeepPolicy.reason` does), not a pass over every repository per item.
        func insideRepository(_ path: String) -> Bool {
            var folder = (path as NSString).deletingLastPathComponent
            while folder.count > 1 {
                if repositories.contains(folder) { return true }
                folder = (folder as NSString).deletingLastPathComponent
            }
            return false
        }
        func isSafe(_ path: String) -> Bool {
            !PathUtils.isInside(path, context.homeLibrary, caseInsensitive: true) && !insideRepository(path)
        }
        let limit = context.options.maxLargeItems
        let folders = topMost(inventory.folders, root: context.realTarget, now: now).filter { isSafe($0.path) }.prefix(limit)
        let files = inventory.emptyFiles.filter { isSafe($0.path) }.sorted { $0.path < $1.path }.prefix(limit)
        let trashable = context.guardChecks(folders.map(\.path) + files.map(\.path))
        func item(_ path: String, modified: Date, isDirectory: Bool, category: String) -> ScanItem {
            ScanItem(url: URL(fileURLWithPath: path, isDirectory: isDirectory), allowedRoot: context.targetURL,
                     title: (path as NSString).lastPathComponent, detail: context.displayFolder(of: path),
                     allocatedSize: 0, logicalSize: 0, category: category, risk: .review, lastUsed: modified,
                     isDirectory: isDirectory, canTrash: trashable[path] == true)
        }
        let folderItems = folders.map {
            item($0.path, modified: Date(timeIntervalSince1970: TimeInterval($0.modified)), isDirectory: true,
                 category: ClutterCatalog.emptyFolders.id)
        }
        let fileItems = files.map {
            item($0.path, modified: $0.modified, isDirectory: false, category: ClutterCatalog.emptyFiles.id)
        }
        return [CategoryResult(info: ClutterCatalog.emptyFolders, items: folderItems, needsPermission: needsPermission),
                CategoryResult(info: ClutterCatalog.emptyFiles, items: fileItems, needsPermission: needsPermission)]
    }
}
