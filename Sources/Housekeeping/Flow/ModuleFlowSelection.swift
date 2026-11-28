import HousekeepingCore

/// The selection: what the screens read per body comes from `ModuleFlow.summary` and `ModuleFlow.index`, built once
/// per selection or result change (M26 P19), so a checkbox toggle costs one pass, not one per reader.
extension ModuleFlow {
    /// One entry per selected ID (an item may be listed in more than one category). One pass over the result: the
    /// screens read `selectedCount`/`selectedSize` per body and call this from their buttons.
    var selectedItems: [ScanItem] { index.selectedItems(selection) }
    var selectedCount: Int { summary.count }
    var selectedSize: Int64 { summary.size }

    func isSelected(_ item: ScanItem) -> Bool { selection.contains(item.id) }

    func toggle(_ item: ScanItem) {
        guard item.canTrash else { return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    /// For any list of items (owner groups, duplicate sets); the per-group and per-category forms below are cached.
    func state(of items: [ScanItem]) -> SelectionState {
        let actionable = items.filter(\.canTrash)
        let count = actionable.filter { selection.contains($0.id) }.count
        return Self.state(selected: count, actionable: actionable.count)
    }

    func state(ofGroup group: CategoryGroup) -> SelectionState {
        Self.state(selected: summary.selectedByGroup[group.id] ?? 0, actionable: index.actionableByGroup[group.id] ?? 0)
    }

    func state(ofCategory category: CategoryResult) -> SelectionState {
        Self.state(selected: summary.selectedByCategory[category.id] ?? 0,
                   actionable: index.actionableByCategory[category.id] ?? 0)
    }

    private static func state(selected: Int, actionable: Int) -> SelectionState {
        if selected == 0 { return .none }
        return selected == actionable ? .all : .some
    }

    /// Something in the group or category can go to the Trash.
    func hasActionable(_ group: CategoryGroup) -> Bool { (index.actionableByGroup[group.id] ?? 0) > 0 }
    func hasActionable(_ category: CategoryResult) -> Bool { (index.actionableByCategory[category.id] ?? 0) > 0 }

    func items(in group: CategoryGroup) -> [ScanItem] { index.itemsByGroup[group.id] ?? [] }
    func size(of group: CategoryGroup) -> Int64 { index.sizeByGroup[group.id] ?? 0 }

    /// Tri-state toggle: anything selected → clear; nothing selected → select all actionable.
    func toggleAll(_ items: [ScanItem]) {
        let actionable = items.filter(\.canTrash)
        if state(of: actionable) == .none {
            selection.formUnion(actionable.map(\.id))
        } else {
            selection.subtract(actionable.map(\.id))
        }
    }

    func selectNone() { selection = [] }
    func selectAll() { selection = Set(index.listings.map(\.item.id)) }
    func selectRecommended() { selection = Set(index.allItems.filter(\.selected).map(\.id)) }
}
