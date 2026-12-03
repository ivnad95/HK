import Observation

/// Which row the pointer is over, as one observable flag per node (M26 P17). Rows read their own node's flag,
/// so a hover change re-evaluates the two rows concerned, not the whole list (`model.hovered` is still the one
/// place it's set; the model keeps these flags in step with it).
@MainActor
final class HoverState {
    @Observable
    final class Flag {
        var isHovered = false
    }

    private var flags: [Int32: Flag] = [:]
    private(set) var current: Int32?

    /// Read in a row's body: that row follows this node's hover alone.
    func isHovered(_ id: Int32) -> Bool { flag(id).isHovered }

    func set(_ id: Int32?) {
        guard current != id else { return }
        if let current { flags[current]?.isHovered = false }
        current = id
        if let id { flag(id).isHovered = true }
    }

    /// Another tree: the flags are keyed by node id, so start over (keeping what's hovered right now).
    func reset() {
        flags = [:]
        if let current { flag(current).isHovered = true }
    }

    private func flag(_ id: Int32) -> Flag {
        if let flag = flags[id] { return flag }
        let flag = Flag()
        flags[id] = flag
        return flag
    }
}
