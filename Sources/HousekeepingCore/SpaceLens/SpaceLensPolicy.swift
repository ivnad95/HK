import Foundation

/// Decides which Space Lens nodes may be selected. Everything is *shown*; protected nodes
/// just can't be selected. The `PathGuard` is consulted last and again when acting.
public struct SpaceLensPolicy: Sendable {
    public enum Protection: Sendable, Equatable {
        case scanRoot
        case groupedFiles
        case unreadable
        case notScanned
        case incomplete
        case photosLibrary
        /// Holds files that live only in iCloud or another cloud service.
        case cloudOnlyItems
        /// A Trash folder, or something already in one.
        case trash
        /// On the startup disk, outside `/Users`, `/Applications` and `/Volumes`.
        case systemArea
        /// A standard folder such as the home folder, `~/Documents` or `/Applications` itself.
        case macOSFolder
        /// Refused by the path guard, with its reason.
        case guarded(String)

        public var explanation: String {
            switch self {
            case .scanRoot: "This is the folder you scanned."
            case .groupedFiles: "Small files are grouped to keep the map fast. Reveal the folder in Finder to pick them one by one."
            case .unreadable: "HouseKeeper couldn't read this folder."
            case .notScanned: "The scan was stopped before this folder was read."
            case .incomplete: "Some folders inside couldn't be read, so it can't be checked as a whole. Open it to choose what's inside."
            case .photosLibrary: "Contains a Photos library. Manage it in Photos."
            case .cloudOnlyItems: "Holds files stored only in the cloud; moving the folder would remove them there too. Open it to choose what's inside."
            case .trash: "Already in the \(TrashWording.name). Empty the \(TrashWording.name) from the sidebar or in Finder to get this space back."
            case .systemArea: "Part of macOS or shared system data. Shown for information only."
            case .macOSFolder: "A standard macOS folder. Open it to choose what's inside."
            case .guarded(let reason): reason
            }
        }
    }

    public let roots: Roots
    let pathGuard: PathGuard
    private let volumeRoot: String
    private let userAreas: [String]
    private let usersFolder: String
    private let homeLibrary: String
    private let trashFolders: [String]
    private let standardFolders: Set<String>

    /// Volume bookkeeping folders: never selectable, wherever they appear.
    static let volumeMetadata: Set<String> = [".trashes", ".spotlight-v100", ".fseventsd", ".documentrevisions-v100",
                                              ".temporaryitems", ".mobilebackups", ".pkinstallsandboxmanager"]

    public init(roots: Roots, pathGuard: PathGuard? = nil) {
        self.roots = roots
        self.pathGuard = pathGuard ?? PathGuard(roots: roots)
        let resolve = { (url: URL) in PathUtils.resolvePartially(url.path).lowercased() }
        volumeRoot = resolve(roots.root)
        usersFolder = resolve(roots.path("/Users"))
        userAreas = ["/Users", "/Applications", "/Volumes"].map { resolve(roots.path($0)) }
        homeLibrary = resolve(roots.home("Library"))
        trashFolders = [resolve(roots.home(".Trash")), resolve(Roots.system.home(".Trash"))]
        let homeFolders = ["", "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures",
                           "Public", "Applications", "Sites"]
        standardFolders = Set(homeFolders.map { resolve(roots.home($0)) }
            + ["/Users", "/Users/Shared", "/Applications", "/Applications/Utilities", "/Volumes"].map { resolve(roots.path($0)) })
    }

    /// Why `id` can't be selected, or nil when it can.
    public func protection(of id: Int32, in tree: SpaceTree) -> Protection? {
        let node = tree[id]
        if id == SpaceTree.rootID { return .scanRoot }
        switch node.kind {
        case .smallerFiles: return .groupedFiles
        case .file, .directory: break
        }
        switch node.status {
        case .unreadable: return .unreadable
        case .notScanned: return .notScanned
        case .complete: break
        }
        let url = tree.url(of: id)
        if let protection = protection(forPath: url.path) { return protection }
        if node.containsPhotosLibrary { return .photosLibrary }
        if node.containsCloudOnlyItems { return .cloudOnlyItems }
        if node.incompleteCount > 0 { return .incomplete }
        do {
            try pathGuard.validate(url, within: tree.rootURL, checkDescendants: false)
            return nil
        } catch {
            if case .denied(_, let rule) = error { return .guarded("Protected location: \(rule). HouseKeeper never moves it.") }
            return .guarded(error.description)
        }
    }

    public func isSelectable(_ id: Int32, in tree: SpaceTree) -> Bool { protection(of: id, in: tree) == nil }

    /// Path-only rules: system areas of the startup disk and standard macOS folders.
    func protection(forPath path: String) -> Protection? {
        guard let location = PathUtils.location(path)?.lowercased() else { return .unreadable }
        if trashFolders.contains(where: { PathUtils.isInside(location, $0) }) { return .trash }
        let components = location.split(separator: "/")
        if components.contains(where: { $0 == ".trashes" }) { return .trash }
        if components.contains(where: { Self.volumeMetadata.contains(String($0)) }) { return .systemArea }
        // Inside a path-guard deny rule: let the guard give its own reason.
        if pathGuard.rules.contains(where: { PathUtils.isInside(location, $0.path, caseInsensitive: true) }) { return nil }
        if standardFolders.contains(location) { return .macOSFolder }
        let parent = (location as NSString).deletingLastPathComponent
        // Each user's home folder itself (other users' too), and the folders macOS keeps in
        // ~/Library (Preferences, Containers, Application Support …): open them to choose.
        if parent == usersFolder || parent == homeLibrary { return .macOSFolder }
        if PathUtils.isInside(location, volumeRoot), !userAreas.contains(where: { PathUtils.isInside(location, $0) }) {
            return .systemArea
        }
        return nil
    }
}
