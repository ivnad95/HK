import AppKit
import HousekeepingCore
import SwiftUI

// What the map and the list ask of a tree, cached per tree (and per selection for `isCovered`): children,
// sphere clouds, folded small files, the list order, protection and selection cover. The caches are stored
// on the model (`SpaceLensModel.swift`) and reset there when the tree changes.
extension SpaceLensModel {
    // MARK: Tree queries (cached per tree)

    func children(of id: Int32) -> [SpaceNode] {
        if let cached = childrenCache[id] { return cached }
        let nodes = tree?.children(of: id) ?? []
        childrenCache[id] = nodes
        return nodes
    }

    /// The sphere map of a folder (picked, packed and cached per folder and viewport shape).
    func cloud(of id: Int32, aspect: Double) -> SphereCloud {
        let key = SphereCloud.Key(folder: id, aspect: SphereCloud.bucket(aspect))
        if let cached = cloudCache[key] { return cached }
        let cloud = SphereCloud(folder: id, children: children(of: id), aspect: key.aspect)
        cloudCache[key] = cloud
        return cloud
    }

    /// The files folded into a "small files" node, read live from its folder (read-only, one
    /// directory listing). For information only: they aren't nodes and can't be selected.
    func smallFiles(in group: Int32) -> [ListedEntry] {
        if let cached = smallFilesCache[group] { return cached }
        guard let tree, tree[group].kind == .smallerFiles else { return [] }
        let folder = tree.parent(of: group)
        let named = Set(tree.childIDs(of: folder).map { tree[$0] }.filter { $0.kind == .file }.map(\.name))
        var files: [ListedEntry] = []
        switch DirectoryListing.list(tree.url(of: folder)) {
        case .success(let entries):
            files = Array(entries.filter { !$0.isDirectory && !$0.isDataless && !named.contains($0.name) }
                .sorted { $0.allocatedSize > $1.allocatedSize }.prefix(200))
        case .failure(let error):
            spaceLensLog.notice("small files listing failed: \(error.localizedDescription, privacy: .public)")
        }
        smallFilesCache[group] = files
        return files
    }

    /// A "small files" row opens by itself when the small files are all its folder holds.
    func isExpanded(_ group: SpaceNode) -> Bool {
        if let choice = groupExpansion[group.id] { return choice }
        return children(of: group.parent).count == 1 && group.fileCount <= 500
    }

    func toggleExpanded(_ group: SpaceNode) { groupExpansion[group.id] = !isExpanded(group) }

    struct SortKey: Hashable {
        let folder: Int32
        let sort: ListSort
    }

    /// The list's order (M26 P17: sorted once per folder and order, not on every list evaluation).
    func sortedChildren(of id: Int32) -> [SpaceNode] {
        let key = SortKey(folder: id, sort: listSort)
        if let cached = sortedCache[key] { return cached }
        let nodes = children(of: id)
        let sorted: [SpaceNode] = switch key.sort {
        case .size: nodes
        case .name: nodes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .date: nodes.sorted { $0.modified > $1.modified }
        }
        sortedCache[key] = sorted
        return sorted
    }

    func protection(of id: Int32) -> SpaceLensPolicy.Protection? {
        if let cached = protectionCache[id] { return cached }
        guard let tree else { return .scanRoot }
        let protection = policy.protection(of: id, in: tree)
        protectionCache[id] = protection
        return protection
    }

    func isCovered(_ id: Int32) -> Bool {
        let selection = selection // read first: callers keep observing it, cached or not
        guard let tree else { return false }
        if let cached = coveredCache[id] { return cached }
        let covered = selection.covers(id, in: tree)
        coveredCache[id] = covered
        return covered
    }

    func toggle(_ id: Int32) {
        guard let tree else { return }
        selection.toggle(id, in: tree, policy: policy)
    }

    var selectedNodes: [SpaceNode] { tree.map { selection.nodes(in: $0) } ?? [] }
    var selectedSize: Int64 { tree.map { selection.totalSize(in: $0) } ?? 0 }
}
