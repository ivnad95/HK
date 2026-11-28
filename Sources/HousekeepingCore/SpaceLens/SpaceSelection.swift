import Foundation

/// The nodes picked for removal. Protected nodes are refused; a node inside a selected
/// folder is covered by it and isn't stored separately.
public struct SpaceSelection: Sendable, Equatable {
    public private(set) var ids: Set<Int32> = []

    public init() {}

    public var isEmpty: Bool { ids.isEmpty }
    public func contains(_ id: Int32) -> Bool { ids.contains(id) }

    /// Selected itself or through a selected folder above it.
    public func covers(_ id: Int32, in tree: SpaceTree) -> Bool {
        ids.contains(id) || ids.contains { tree.isAncestor($0, of: id) }
    }

    /// Selects or deselects `id`. Returns false (and changes nothing) when the node is
    /// protected or already covered by a selected folder.
    @discardableResult
    public mutating func toggle(_ id: Int32, in tree: SpaceTree, policy: SpaceLensPolicy) -> Bool {
        if ids.contains(id) {
            ids.remove(id)
            return true
        }
        guard !covers(id, in: tree), policy.isSelectable(id, in: tree) else { return false }
        ids = ids.filter { !tree.isAncestor(id, of: $0) }
        ids.insert(id)
        return true
    }

    public mutating func remove(_ id: Int32) { ids.remove(id) }
    public mutating func removeAll() { ids.removeAll() }

    /// Drops nodes that no longer exist in `tree` (e.g. after a move to the Trash).
    public mutating func prune(in tree: SpaceTree) {
        ids = ids.filter { Int($0) < tree.nodeCount && !tree.isGone($0) }
    }

    /// Selected nodes, largest first.
    public func nodes(in tree: SpaceTree) -> [SpaceNode] {
        ids.filter { !tree.isGone($0) }.map { tree[$0] }.sorted { $0.size > $1.size }
    }

    public func totalSize(in tree: SpaceTree) -> Int64 {
        nodes(in: tree).reduce(0) { $0 + $1.size }
    }
}
