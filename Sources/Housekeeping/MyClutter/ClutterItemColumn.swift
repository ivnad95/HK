import HousekeepingCore
import SwiftUI

/// Third column: the category's tile, title and explanation, its facet filters, then the files. Duplicate sets and
/// similar-image groups are sections with the recommended keeper first.
struct ClutterItemColumn: View {
    @Environment(AppModel.self) private var appModel
    @Bindable var model: ClutterModel
    let flow: ModuleFlow
    /// Below 450 pt, keepers show a compact seal instead of "Keep · oldest", so names keep their room.
    @State private var compact = false

    static func usesSections(_ category: CategoryResult) -> Bool {
        category.id.hasPrefix("dupes.") && category.id != ClutterCatalog.unchecked.id || category.id == ClutterCatalog.similarImages.id
    }

    /// "2 sets · frees 3.6 MB", "9 items · 212.9 MB", "Needs access" or "None" (column rows and the header).
    static func line(_ category: CategoryResult, report: ClutterReport?) -> String {
        if category.needsPermission != nil && category.items.isEmpty { return "Needs access" }
        if category.items.isEmpty { return "None" }
        let sets = report?.sets(in: category.id) ?? []
        if !sets.isEmpty {
            let noun = sets[0].kind == .duplicates ? "set" : "group"
            return "\(sets.count) \(noun)\(sets.count == 1 ? "" : "s") · frees \(Format.bytes(sets.reduce(0) { $0 + $1.reclaimable }))"
        }
        return "\(Format.items(category.items.count)) · \(Format.bytes(category.totalSize))"
    }

    var body: some View {
        if let category = flow.focusedCategory {
            VStack(alignment: .leading, spacing: 0) {
                header(category)
                Rectangle().fill(Palette.cream.opacity(0.08)).frame(height: 1).padding(.horizontal, Metrics.gap)
                    .accessibilityHidden(true)
                if Self.usesSections(category) {
                    sectionList(category, model.sections(category, flow: flow))
                } else {
                    flatList(category, model.visibleItems(category, flow: flow))
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width < 450 } action: { compact = $0 }
        } else {
            ClutterEmptyState(symbol: "sidebar.left", tint: IconTile.neutral, title: "Choose a category",
                              message: "Its files show up here, with an explanation of what they are.")
        }
    }

    private func header(_ category: CategoryResult) -> some View {
        let line = Self.line(category, report: model.report)
        return VStack(alignment: .leading, spacing: Metrics.control) {
            HStack(spacing: Metrics.inner) {
                IconTile(symbol: category.info.symbol, accent: ModuleStyle.of(.myClutter).accent, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(category.info.title).font(TypeScale.columnTitle).accessibilityAddTraits(.isHeader)
                    Text(line)
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.tertiary)
                        .monospacedDigit()
                        .rollingNumber(Double(category.totalSize))
                }
            }
            Text(category.info.explanation)
                .font(TypeScale.body)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if category.needsPermission != nil || !category.info.actionable || category.note != nil {
                let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.inset)) : AnyLayout(HStackLayout(spacing: Metrics.inset))
                layout {
                    if let need = category.needsPermission { StatusChip(need: need) }
                    if !category.info.actionable { Chip(text: "List only", symbol: "eye") }
                    if let note = category.note { Chip(text: note, symbol: "info.circle") }
                }
            }
            facets(category)
            // With nothing listed, the empty state below carries the link instead.
            if category.needsPermission == .fullDiskAccess && !category.items.isEmpty {
                Button("Open Full Disk Access Settings") { appModel.openFullDiskAccessSettings() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(.horizontal, Metrics.header)
        .padding(.top, Metrics.section)
        .padding(.bottom, Metrics.gap)
    }

    @ViewBuilder private func facets(_ category: CategoryResult) -> some View {
        switch category.info.group.id {
        case ClutterCatalog.large.id:
            let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.compact)) : AnyLayout(HStackLayout(spacing: Metrics.compact))
            layout {
                FacetMenu(name: "Size", symbol: "arrow.up.left.and.arrow.down.right", selection: $model.sizeBand,
                          options: [(SizeBand?.none, "Any size")] + SizeBand.allCases.map { (SizeBand?.some($0), $0.title) })
                FacetMenu(name: "Last opened", symbol: "clock", selection: $model.accessAge,
                          options: AccessAge.allCases.map { ($0, $0.title) }, prefix: "Last opened: ")
            }
        case ClutterCatalog.duplicates.id where category.id != ClutterCatalog.unchecked.id:
            Toggle("Fresh only: copies made in the last 3 months", isOn: $model.freshOnly)
                .toggleStyle(FilterChipStyle())
        case ClutterCatalog.similar.id:
            Toggle("Recent only: pictures from the last 30 days", isOn: $model.recentOnly)
                .toggleStyle(FilterChipStyle())
        default:
            EmptyView()
        }
    }

    @ViewBuilder private func flatList(_ category: CategoryResult, _ items: [ScanItem]) -> some View {
        if items.isEmpty {
            empty(category, filtered: !category.items.isEmpty)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in ClutterItemRow(model: model, flow: flow, item: item).padding(.horizontal, Metrics.compact) }
                }
                .padding(.vertical, Metrics.inset)
            }
        }
    }

    @ViewBuilder private func sectionList(_ category: CategoryResult, _ sections: [ClutterModel.Section]) -> some View {
        if sections.isEmpty {
            empty(category, filtered: !category.items.isEmpty)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.items) { item in
                                ClutterItemRow(model: model, flow: flow, item: item,
                                               role: item.id == section.group.keeper ? .keeper(section.group.kind) : .member(section.group.kind),
                                               thumbnail: category.id == ClutterCatalog.similarImages.id
                                                   || category.id == "dupes.images", compact: compact)
                                    .padding(.horizontal, Metrics.compact)
                            }
                            .padding(.bottom, Metrics.pair)
                        } header: {
                            SetHeader(model: model, flow: flow, section: section)
                        }
                    }
                }
                .padding(.top, Metrics.tight)
                .padding(.bottom, Metrics.inner)
            }
        }
    }

    @ViewBuilder private func empty(_ category: CategoryResult, filtered: Bool) -> some View {
        if filtered {
            ClutterEmptyState(symbol: "line.3.horizontal.decrease", tint: IconTile.neutral, title: "No matches",
                              count: "0 of \(Format.items(category.items.count))",
                              message: "Nothing here matches the search or filters. Clear the search or turn a filter off.")
        } else if category.needsPermission == .fullDiskAccess {
            ClutterAccessState(message: "macOS hasn't let HouseKeeper read this folder yet. Allow it under Full Disk Access, then scan again.")
        } else {
            ClutterEmptyState(symbol: "checkmark.circle", tint: Palette.mint, title: "Nothing to tidy", count: "0 items",
                              message: "Nothing of this kind turned up in \(model.targetDisplay).")
        }
    }
}

/// Header of one duplicate set or similar-image group, pinned over the list: rows pass under it, softened by a
/// short fade at its lower edge.
private struct SetHeader: View {
    let model: ClutterModel
    let flow: ModuleFlow
    let section: ClutterModel.Section

    var body: some View {
        let items = section.items
        let kind = section.group.kind
        let name = items.first { $0.id == section.group.keeper }?.title ?? items.first?.title ?? section.group.title
        HStack(spacing: Metrics.control) {
            TriCheckbox(state: flow.state(of: items), enabled: items.contains(where: \.canTrash),
                        label: "Every copy but one of \(section.group.title)") { toggle(items) }
            IconTile(symbol: kind == .duplicates ? "square.on.square" : "photo.stack",
                     accent: ModuleStyle.of(.myClutter).accent, size: 20)
            Text(name).font(TypeScale.rowTitle).lineLimit(1).truncationMode(.middle)
            Badge(text: kind == .duplicates ? (items.count == 1 ? "1 copy" : "\(items.count) copies") : "\(items.count) similar")
            Spacer(minLength: 8)
            Text("frees \(Format.bytes(section.group.reclaimable))")
                .font(TypeScale.rowTitle)
                .foregroundStyle(Palette.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, Metrics.header)
        .padding(.vertical, Metrics.compact)
        .background {
            Rectangle().fill(.ultraThinMaterial)
                .overlay(Palette.backgroundTop.opacity(0.75))
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.92),
                                             .init(color: .black.opacity(0.0), location: 1)],
                                     startPoint: .top, endPoint: .bottom))
        }
        // A heading for the set, with the "every copy but one" checkbox as its action.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(section.group.title)
        .accessibilityValue("\(Format.items(items.count)), frees \(Format.bytes(section.group.reclaimable))")
        .accessibilityAddTraits(.isHeader)
        .accessibilityActions {
            if items.contains(where: \.canTrash) {
                Button(flow.state(of: items) == .none ? "Select every copy but one" : "Deselect the copies") { toggle(items) }
            }
        }
    }

    private func toggle(_ items: [ScanItem]) {
        if flow.state(of: items) == .none { model.select(items, flow: flow) } else { model.deselect(items, flow: flow) }
    }
}
