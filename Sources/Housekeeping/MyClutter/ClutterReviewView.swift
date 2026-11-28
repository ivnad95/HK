import HousekeepingCore
import SwiftUI

/// Three floating glass columns: lens → category → items (with facets, and duplicate sets as sections), under the
/// page header and above one glass action capsule.
struct ClutterReviewView: View {
    @Bindable var model: ClutterModel
    @Bindable var flow: ModuleFlow
    @Namespace private var lensFocus
    @Namespace private var categoryFocus
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: Metrics.inner) {
                lensColumn.frame(width: 220).reviewPanel()
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Groups")
                categoryColumn.frame(width: 250).reviewPanel()
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Categories")
                ClutterItemColumn(model: model, flow: flow).frame(maxWidth: .infinity).reviewPanel()
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Files")
            }
            .padding(.horizontal, Metrics.inner)
            ClutterActionBar(model: model, flow: flow)
                .padding(Metrics.inner)
        }
    }

    /// Items the Select menu acts on: what's shown in the third column right now.
    private var shownItems: [ScanItem] {
        guard let category = flow.focusedCategory else { return [] }
        if ClutterItemColumn.usesSections(category) {
            return model.sections(category, flow: flow).flatMap(\.items)
        }
        return model.visibleItems(category, flow: flow)
    }

    private var header: some View {
        let style = ModuleStyle.of(.myClutter)
        return PageHeader(title: "Review", accent: style.accent, eyebrow: (style.symbol, style.title),
                          onBack: { flow.phase = .results }, backLabel: "Back to results") {
            AppsHeaderSearch(prompt: "Search files", text: $flow.search) // own readable placeholder (M22 CT-4)
            Menu {
                Picker("Sort by", selection: $flow.sort) {
                    ForEach(ModuleFlow.SortKey.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(flow.sort.rawValue, systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(SecondaryButtonStyle())
            .fixedSize()
            .accessibilityLabel("Sort")
            .accessibilityValue(flow.sort.rawValue)
            Menu {
                Button("Recommended") { flow.selectRecommended() }
                Button("All Shown") { model.select(shownItems, flow: flow) }
                Button("None") { flow.selectNone() }
            } label: {
                Label("Select", systemImage: "checklist")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(SecondaryButtonStyle())
            .fixedSize()
            .help("Selecting never includes every copy of a set: one always stays.")
            .accessibilityLabel("Select files")
        }
        .padding(.horizontal, -Metrics.page + 16) // the columns sit 12 pt from the edge; the header lines up with them
    }

    private var lensColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.pair) {
                ColumnCaption(text: "Groups")
                ForEach(flow.result?.groups ?? []) { group in
                    let items = flow.items(in: group)
                    ClutterColumnRow(
                        state: flow.state(ofGroup: group), selectable: flow.hasActionable(group),
                        symbol: group.symbol, title: group.title, subtitle: lensSubtitle(group, items),
                        focused: flow.focusedGroup?.id == group.id, highlight: lensFocus,
                        onToggle: { toggle(items) },
                        onFocus: {
                            Motion.perform(reduceMotion, Motion.snappy) {
                                flow.focusedGroupID = group.id
                                flow.focusedCategoryID = nil
                            }
                        })
                }
            }
            .padding(Metrics.inset)
        }
    }

    @ViewBuilder private var categoryColumn: some View {
        let categories = flow.focusedGroup.map { flow.result?.categories(in: $0) ?? [] } ?? []
        if flow.focusedGroup == nil {
            ClutterEmptyState(symbol: "sidebar.left", tint: IconTile.neutral, title: "Choose a group",
                              message: "Pick one on the left to see its categories.")
        } else if categories.isEmpty {
            ClutterEmptyState(symbol: "checkmark.circle", tint: Palette.mint, title: "Nothing here", count: "0 items",
                              message: "Nothing of this kind turned up in \(model.targetDisplay).")
        } else {
            categoryList(categories)
        }
    }

    private func categoryList(_ categories: [CategoryResult]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.pair) {
                ColumnCaption(text: flow.focusedGroup?.id == ClutterCatalog.downloads.id ? "Sources" : "Categories")
                ForEach(categories) { category in
                    ClutterColumnRow(
                        state: flow.state(ofCategory: category), selectable: flow.hasActionable(category),
                        symbol: category.info.symbol, title: category.info.title,
                        subtitle: ClutterItemColumn.line(category, report: model.report), focused: flow.focusedCategory?.id == category.id,
                        highlight: categoryFocus,
                        badge: category.needsPermission == .fullDiskAccess ? "lock.shield" : nil,
                        onToggle: { toggle(category.items) },
                        onFocus: { Motion.perform(reduceMotion, Motion.snappy) { flow.focusedCategoryID = category.id } })
                    .opacity(category.items.isEmpty ? 0.55 : 1)
                }
            }
            .padding(Metrics.inset)
        }
    }

    /// Duplicates and similar images show what removing the extra copies would free.
    private func lensSubtitle(_ group: CategoryGroup, _ items: [ScanItem]) -> String {
        let sets = model.report?.sets.filter { $0.category.hasPrefix(group.id == ClutterCatalog.duplicates.id ? "dupes." : "similar.") }
        if group.id == ClutterCatalog.duplicates.id || group.id == ClutterCatalog.similar.id, let sets {
            return sets.isEmpty ? "None" : "frees \(Format.bytes(sets.reduce(0) { $0 + $1.reclaimable }))"
        }
        return items.isEmpty ? "None" : Format.bytes(Self.uniqueSize(items))
    }

    private func toggle(_ items: [ScanItem]) {
        if flow.state(of: items) == .none { model.select(items, flow: flow) } else { model.deselect(items, flow: flow) }
    }

    static func uniqueSize(_ items: [ScanItem]) -> Int64 {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }.reduce(0) { $0 + $1.allocatedSize }
    }
}

/// A column's quiet small-caps heading.
private struct ColumnCaption: View {
    let text: String
    var body: some View {
        SectionCaption(text).padding(.leading, Metrics.control).padding(.top, Metrics.inset).padding(.bottom, Metrics.inset)
    }
}

/// A row in the first two columns: checkbox, icon tile, title, subtitle. The focused row sits in the tinted
/// capsule that glides between rows; hover shows a quieter fill.
struct ClutterColumnRow: View {
    let state: ModuleFlow.SelectionState
    let selectable: Bool
    let symbol: String
    let title: String
    let subtitle: String
    let focused: Bool
    let highlight: Namespace.ID
    var badge: String?
    let onToggle: () -> Void
    let onFocus: () -> Void

    var body: some View {
        let accent = ModuleStyle.of(.myClutter).accent
        ListRow(title: title, subtitle: subtitle, icon: .tile(symbol, accent), iconSize: 26, selected: focused,
                accent: accent, titleTruncation: .middle, selection: highlight) {
            TriCheckbox(state: state, enabled: selectable, label: title, action: onToggle)
        } trailing: {
            if let badge { Image(systemName: badge).font(TypeScale.caption).foregroundStyle(Palette.warning).accessibilityHidden(true) }
        }
        .onTapGesture(perform: onFocus)
        // Full Keyboard Access: Tab reaches the row, Return or Space opens it (the checkbox stays its own stop).
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.return, .space]) { _ in onFocus(); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([subtitle, selectionText, badge == nil ? nil : "needs Full Disk Access"]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(focused ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint("Shows its items")
        .accessibilityAction { onFocus() }
        .accessibilityActions {
            if selectable { Button(state == .none ? "Select" : "Deselect", action: onToggle) }
        }
    }

    private var selectionText: String {
        guard selectable else { return "list only" }
        return switch state {
        case .none: "none selected"
        case .some: "partly selected"
        case .all: "all selected"
        }
    }
}
