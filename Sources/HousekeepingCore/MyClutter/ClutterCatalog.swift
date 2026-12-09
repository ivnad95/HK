import Foundation

/// Lenses (result cards) and categories for My Clutter (SPEC §2.6). Explanations are local text.
public enum ClutterCatalog {
    public static let large = CategoryGroup(
        id: "large", title: "Large & Old Files", symbol: "doc.badge.clock",
        summary: "Big files, and how long it's been since you last opened them.")
    public static let duplicates = CategoryGroup(
        id: "duplicates", title: "Duplicates", symbol: "square.on.square",
        summary: "Exact copies of the same file. One copy of every set always stays.")
    public static let similar = CategoryGroup(
        id: "similar", title: "Similar Images", symbol: "photo.on.rectangle.angled",
        summary: "Pictures that look nearly the same: bursts, edits and resized copies.")
    public static let downloads = CategoryGroup(
        id: "downloads", title: "Downloads", symbol: "arrow.down.circle",
        summary: "What's in your Downloads folder, by the site or app it came from.")

    /// M24b: empty folders and zero-byte files. Tidying, not space.
    public static let tidy = CategoryGroup(
        id: "tidy", title: "Empty Folders & Files", symbol: "folder.badge.minus",
        summary: "Folders with nothing in them and files with nothing in them. Tidying, not space.")

    public static let lenses = [large, duplicates, similar, downloads, tidy]

    public static let emptyFolders = CategoryInfo(
        id: "tidy.folders", group: tidy, title: "Empty Folders", symbol: "folder",
        explanation: "Folders with nothing in them (a .DS_Store file doesn't count), untouched for at least a week. Of a nest of empty folders only the outermost is listed. Folders in your Library folder, in iCloud Drive or inside a code project are left alone: apps and build tools expect them. Nothing is preselected, and removing one frees no space.",
        actionable: true)

    public static let emptyFiles = CategoryInfo(
        id: "tidy.files", group: tidy, title: "Zero-byte Files", symbol: "doc",
        explanation: "Files with no contents at all. Some are leftovers of a failed save or copy; others are markers an app or build tool relies on, so files in your Library folder, in iCloud Drive or inside a code project are left out. Nothing is preselected, and removing one frees no space.",
        actionable: true)

    public static func largeCategory(_ kind: FileKind) -> CategoryInfo {
        let what: String = switch kind {
        case .archives: "Archives and disk images, such as .zip and .dmg files. Once you've opened or installed what's inside, the archive itself is often no longer needed."
        case .documents: "Big documents: PDFs, presentations, spreadsheets and text files."
        case .videos: "Videos and screen recordings. These are usually the biggest files on a Mac."
        case .images: "Big pictures, such as camera RAW files and large exports."
        case .other: "Everything else, including apps, libraries and other packages, which are shown as one item."
        }
        return CategoryInfo(
            id: "large.\(kind.rawValue)", group: large, title: kind == .other ? "Other Big Files" : "Big \(kind.title)",
            symbol: kind.symbol,
            explanation: what + " Files of 10 MB or more are listed with when they were last opened. Nothing is preselected, so check each one before moving it to the \(TrashWording.name).",
            actionable: true)
    }

    public static func duplicateCategory(_ kind: FileKind) -> CategoryInfo {
        CategoryInfo(
            id: "dupes.\(kind.rawValue)", group: duplicates,
            title: kind == .other ? "Other Duplicates" : "Duplicate \(kind.title)", symbol: kind.symbol,
            explanation: "Files with exactly the same contents, confirmed by checking each file's full contents. In each set the oldest copy is kept and the others are preselected, except copies in your Pictures or Documents folders, which you choose yourself. You can never select every copy of a set.",
            actionable: true)
    }

    public static let unchecked = CategoryInfo(
        id: "dupes.icloud", group: duplicates, title: "Not Downloaded", symbol: "icloud",
        explanation: "These files are kept in iCloud and aren't downloaded to this Mac. They're the same size as other files here, so they might be copies, but HouseKeeper never downloads a file to check it. They're listed for information only.",
        actionable: false)

    public static let similarImages = CategoryInfo(
        id: "similar.images", group: similar, title: "Similar Images", symbol: "photo.stack",
        explanation: "Pictures that look nearly the same, compared with a small visual fingerprint. They aren't identical, so nothing is preselected. The suggested keeper is the version with the most pixels, and at least one picture in every group always stays.",
        actionable: true)

    public static func downloadCategory(_ source: DownloadOrigins.Source) -> CategoryInfo {
        let (title, symbol, origin): (String, String, String) = switch source.kind {
        case .site: (source.name, "globe", "were downloaded from \(source.name)")
        case .app: (source.name, "app.badge", "were saved by \(source.name)")
        case .unknown: ("Unknown Source", "questionmark.folder", "have no record of where they came from")
        }
        return CategoryInfo(
            id: source.id, group: downloads, title: title, symbol: symbol,
            explanation: "Files in your Downloads folder that \(origin), based on the download information macOS stores with each file. Only unfinished downloads untouched for a day and installers of apps you already have are preselected: check everything else before you move it to the \(TrashWording.name).",
            actionable: true)
    }

    public static let downloadsEmpty = CategoryInfo(
        id: "downloads.none", group: downloads, title: "Downloads", symbol: "arrow.down.circle",
        explanation: "Files in your Downloads folder, grouped by the site or app they came from. This list is for information only.",
        actionable: false)
}
