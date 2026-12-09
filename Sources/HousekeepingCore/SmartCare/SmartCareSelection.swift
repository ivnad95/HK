import Foundation

/// The act-time check for duplicate sets in Smart Care and My Clutter: "one copy of every set always
/// stays on disk", extended to copies that sit *inside* a selected folder (another part's, or a
/// Downloads folder), because moving the folder would take that copy with it.
public enum SmartCareSelection {
    public static let heldBackReason = "Kept: the other copies of this file are no longer on disk, or would go to the \(TrashWording.name) too, so this may be the last one."

    /// The items (from `items`, the confirmed selection) that must stay. `listed` is everything the result lists:
    /// an unselected copy only counts while it still has its scanned size.
    public static func heldBack(_ items: [ScanItem], sets: [ClutterSet], listed: [ScanItem] = [],
                                stillThere: (String, Int64?) -> Bool = ClutterSelection.fileMatches) -> [ScanItem] {
        guard !sets.isEmpty, !items.isEmpty else { return [] }
        let selectedIDs = Set(items.map(\.id))
        let folders = items.filter(\.isDirectory).map { PathUtils.normalize($0.url.path) }
        var going = selectedIDs
        for member in sets.flatMap(\.members) where !going.contains(member) {
            let path = PathUtils.normalize(member)
            if folders.contains(where: { PathUtils.isStrictlyInside(path, $0) }) { going.insert(member) }
        }
        let sizes = Dictionary(listed.map { ($0.id, $0.logicalSize) }) { first, _ in first }
        let held = ClutterSelection.heldBack(selected: going, sets: sets, sizes: sizes, stillThere: stillThere)
        guard !held.isEmpty else { return [] }
        // A selected folder that holds a held-back copy stays as well.
        let heldPaths = held.map { PathUtils.normalize($0) }
        return items.filter { item in
            held.contains(item.id) || (item.isDirectory && heldPaths.contains {
                PathUtils.isStrictlyInside($0, PathUtils.normalize(item.url.path))
            })
        }
    }
}
