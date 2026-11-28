import HousekeepingCore
import Observation

/// Which sphere or row the pointer is over, as one observable flag per node (M26 P17). Views read their own
/// node's flag, so a hover change re-evaluates the two spheres and two rows concerned, not every one of them
/// (`model.hovered` is still the one place it's set; the model keeps these flags in step with it).
@MainActor
final class HoverState {
    @Observable
    final class Flag {
        var isHovered = false
    }

    private var flags: [Int32: Flag] = [:]
    private(set) var current: Int32?

    /// Read in a view's body: that view follows this node's hover alone.
    func isHovered(_ id: Int32) -> Bool { flag(id).isHovered }

    /// The "N smaller items" sphere isn't a node: its flag sits under `SphereLayout.groupID`.
    var group: Bool {
        get { isHovered(SphereLayout.groupID) }
        set { if flag(SphereLayout.groupID).isHovered != newValue { flag(SphereLayout.groupID).isHovered = newValue } }
    }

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
