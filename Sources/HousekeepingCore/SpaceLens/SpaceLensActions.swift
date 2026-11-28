import Foundation

/// Space Lens removal: selected nodes → `TrashService` (allowed root = the scanned folder) →
/// a tree without them. Undo puts the batch back and restores the nodes that came back.
public enum SpaceLensActions {
    public struct TrashResult: Sendable {
        public let outcome: TrashOutcome
        /// The tree before the move, kept for Undo.
        public let before: SpaceTree
        public let after: SpaceTree
        public let movedIDs: Set<Int32>
        /// Real location (as recorded in the ledger) of each requested node.
        public let locations: [Int32: String]
        /// Selected nodes the policy refused at action time (never sent to the Trash).
        public let refused: [Int32]
    }

    public static func trash(_ selection: SpaceSelection, in tree: SpaceTree, policy: SpaceLensPolicy,
                             service: TrashService,
                             progress: (@Sendable (_ done: Int, _ total: Int, _ current: String) -> Void)? = nil) -> TrashResult {
        var requests: [TrashRequest] = []
        var locations: [Int32: String] = [:]
        var refused: [Int32] = []
        for node in selection.nodes(in: tree) {
            // Inside another selected folder: it goes along with that folder.
            if selection.ids.contains(where: { tree.isAncestor($0, of: node.id) }) { continue }
            // Re-check: the selection may be stale, and protected nodes never move.
            guard policy.isSelectable(node.id, in: tree) else {
                refused.append(node.id)
                continue
            }
            let url = tree.url(of: node.id)
            requests.append(TrashRequest(url: url, allowedRoot: tree.rootURL, knownBytes: tree.size(of: node.id),
                                         measuredAt: tree.stats.startedAt))
            if let location = PathUtils.location(url.path) { locations[node.id] = location }
        }
        let outcome = service.moveToTrash(requests, module: .spaceLens, progress: progress)
        let movedPaths = Set(outcome.moved.map(\.original))
        let moved = Set(locations.filter { movedPaths.contains($0.value) }.keys)
        return TrashResult(outcome: outcome, before: tree, after: tree.removing(moved), movedIDs: moved,
                           locations: locations, refused: refused)
    }

    /// Puts the batch back. The returned tree shows every node that is back in place.
    public static func undo(_ result: TrashResult, service: TrashService) -> (outcome: UndoOutcome, tree: SpaceTree) {
        let undo = service.undo(batch: result.outcome.batch)
        let restored = Set(undo.restored.map(\.original))
        let stillGone = result.movedIDs.filter { !restored.contains(result.locations[$0] ?? "") }
        return (undo, result.before.removing(stillGone))
    }
}
