import HousekeepingCore
import SwiftUI

/// Three columns: group → category → items (grouped by owning app), plus a bottom bar in one glass capsule.
struct ReviewView: View {
    @Bindable var flow: ModuleFlow
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @State private var showingCompactFilters = false

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { geometry in
                if geometry.size.width < 900 {
                    VStack(alignment: .leading, spacing: Metrics.compact) {
                        Button { showingCompactFilters.toggle() } label: {
                            Label("Groups & categories", systemImage: "line.3.horizontal.decrease.circle")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .popover(isPresented: $showingCompactFilters) {
                            HStack(spacing: Metrics.inner) {
                                GroupColumn(flow: flow).frame(width: 220).reviewPanel()
                                CategoryColumn(flow: flow).frame(width: 250).reviewPanel()
                            }
                            .padding(Metrics.inner)
                            .frame(height: 400)
                        }
                        ItemColumn(flow: flow).frame(maxWidth: .infinity, maxHeight: .infinity).reviewPanel()
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel("Items")
                    }
                } else {
                    HStack(spacing: Metrics.inner) {
                        GroupColumn(flow: flow).frame(width: 220).reviewPanel()
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel("Groups")
                        CategoryColumn(flow: flow).frame(width: 250).reviewPanel()
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel("Categories")
                        ItemColumn(flow: flow).frame(maxWidth: .infinity).reviewPanel()
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel("Items")
                    }
                }
            }
            .padding(.horizontal, Metrics.inner)
            bottomBar
                .padding(.horizontal, Metrics.inner)
                .padding(.vertical, Metrics.inner)
        }
    }

    private var header: some View {
        let style = flow.style ?? ModuleStyle.of(flow.module)
        return PageHeader(title: "Review", accent: style.accent, eyebrow: (style.symbol, style.title),
                          onBack: { flow.phase = .results }, backLabel: "Back to results") {
            AppsHeaderSearch(prompt: "Search items", text: $flow.search) // own readable placeholder (M22 CT-4)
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
                Button("All") { flow.selectAll() }
                Button("None") { flow.selectNone() }
            } label: {
                Label("Select", systemImage: "checklist")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(SecondaryButtonStyle())
            .fixedSize()
            .accessibilityLabel("Select items")
        }
        .padding(.horizontal, -Metrics.page + 16) // the columns sit 12 pt from the edge; the header lines up with them
    }

    private var bottomBar: some View {
        let count = flow.selection.count
        let movableCount = flow.selectedMovableCount
        let movableBytes = flow.selectedMovableSize
        let heldCount = flow.readiness.heldCount
        let summary: String = if count == 0 {
            "Nothing selected"
        } else if movableCount == 0 {
            "\(Format.items(count)) selected · nothing can move as is"
        } else {
            "\(Format.items(movableCount)) estimated movable · \(Format.bytes(movableBytes))"
                + (heldCount > 0 ? " · \(Format.items(heldCount)) held" : "")
        }
        return GlassGroup(spacing: Metrics.gap) {
            HStack(spacing: Metrics.inset) {
                HStack(spacing: Metrics.inner) {
                    Image(systemName: count == 0 ? "circle.dashed" : "checkmark.circle.fill")
                        .font(TypeScale.lead)
                        .foregroundStyle(count == 0 ? Palette.tertiary : Palette.amber)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .accessibilityHidden(true)
                    Text(summary)
                        .font(TypeScale.bodyStrong)
                        .monospacedDigit()
                        .rollingNumber(Double(movableBytes))
                        .accessibilityLabel("Selection")
                        .accessibilityValue(count == 0 ? "Nothing selected"
                                             : "\(Format.items(count)) selected, \(Format.items(movableCount)) estimated movable, \(Format.bytes(movableBytes))")
                    Spacer(minLength: 8)
                    Label("Goes to the \(TrashWording.name), with Undo", systemImage: "arrow.uturn.backward")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.tertiary)
                        .lineLimit(1)
                }
                .padding(.leading, Metrics.section)
                .padding(.trailing, Metrics.gap)
                .frame(height: 44)
                .glassCapsule()
                Button(movableCount > 0 ? "Move to \(TrashWording.name)…" : "Review Move…") {
                    flow.requestTrash(flow.selectedItems)
                }
                .buttonStyle(PrimaryButtonStyle())
                .frame(minHeight: 44)
                .disabled(count == 0)
                .accessibilityHint(count == 0 ? "Select items first"
                                     : "Asks for confirmation before moving anything. Items that cannot move are listed with reasons.")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection actions")
    }
}

private struct GroupColumn: View {
    let flow: ModuleFlow
    @Namespace private var highlight
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.pair) {
                ColumnCaption(text: "Groups")
                ForEach(flow.result?.groups ?? []) { group in
                    let items = flow.items(in: group)
                    ColumnRow(
                        selectionState: flow.state(ofGroup: group),
                        selectable: flow.hasActionable(group),
                        symbol: group.symbol, title: group.title,
                        size: flow.size(of: group),
                        focused: flow.focusedGroup?.id == group.id,
                        accent: (flow.style ?? ModuleStyle.of(flow.module)).accent,
                        highlight: highlight,
                        sizeText: items.isEmpty ? "None" : nil,
                        onToggle: { flow.toggleAll(items) },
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
}

private struct CategoryColumn: View {
    let flow: ModuleFlow
    @Namespace private var highlight
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.pair) {
                if let result = flow.result, let group = flow.focusedGroup {
                    ColumnCaption(text: "Categories")
                    ForEach(result.categories(in: group)) { category in
                        ColumnRow(
                            selectionState: flow.state(ofCategory: category),
                            selectable: flow.hasActionable(category),
                            symbol: category.info.symbol, title: category.info.title, size: category.totalSize,
                            focused: flow.focusedCategory?.id == category.id,
                            accent: (flow.style ?? ModuleStyle.of(flow.module)).accent,
                            highlight: highlight,
                            badge: category.needsPermission == .fullDiskAccess ? "lock.shield" : nil,
                            sizeText: category.isMeasuring ? "Measuring…"
                                : category.needsPermission != nil && category.items.isEmpty ? "Needs access"
                                : category.items.isEmpty ? "None" : nil,
                            working: category.isMeasuring,
                            onToggle: { flow.toggleAll(category.items) },
                            onFocus: { Motion.perform(reduceMotion, Motion.snappy) { flow.focusedCategoryID = category.id } })
                    }
                }
            }
            .padding(Metrics.inset)
        }
    }
}

/// A column's quiet small-caps heading.
private struct ColumnCaption: View {
    let text: String
    var body: some View {
        SectionCaption(text).padding(.leading, Metrics.control).padding(.top, Metrics.inset).padding(.bottom, Metrics.inset)
    }
}

/// A row in the first two columns: checkbox, icon tile, title, size. The focused row sits in the gliding capsule.
private struct ColumnRow: View {
    let selectionState: ModuleFlow.SelectionState
    let selectable: Bool
    let symbol: String
    let title: String
    let size: Int64
    let focused: Bool
    let accent: Color
    let highlight: Namespace.ID
    var badge: String?
    var sizeText: String?
    var working = false
    let onToggle: () -> Void
    let onFocus: () -> Void

    var body: some View {
        ListRow(title: title, subtitle: sizeText ?? Format.bytes(size), icon: .tile(symbol, accent), iconSize: 26,
                selected: focused, accent: accent, selection: highlight, working: working) {
            TriCheckbox(state: selectionState, enabled: selectable, label: title, action: onToggle)
        } trailing: {
            if let badge {
                Image(systemName: badge).font(TypeScale.caption).foregroundStyle(Palette.warning).accessibilityHidden(true)
            }
        }
        .onTapGesture(perform: onFocus)
        // Full Keyboard Access: Tab reaches the row, Return or Space opens it (the checkbox stays its own stop).
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.return, .space]) { _ in onFocus(); return .handled }
        // One element: activating shows its items; a named action toggles its checkbox.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([sizeText ?? Format.bytes(size), selectable ? selectionState.spoken : "list only",
                             badge != nil ? "needs Full Disk Access" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(focused ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(.default, onFocus)
        .accessibilityAction(named: selectionState == .none ? "Select all" : "Deselect all") {
            if selectable { onToggle() }
        }
    }
}

struct TriCheckbox: View {
    let state: ModuleFlow.SelectionState
    let enabled: Bool
    let label: String
    let action: () -> Void
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Button {
            Haptic.tick()
            action()
        } label: {
            Image(systemName: enabled ? symbol : "lock")
                .font(TypeScale.lead)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .symbolEffect(.bounce, value: reduceMotion ? ModuleFlow.SelectionState.none : state)
                .foregroundStyle(enabled ? (state == .none ? Palette.secondary : Palette.amber) : Palette.tertiary)
                .frame(width: 24, height: 24) // hit target (M22 HT-1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(enabled ? "Select" : "Listed for information only")
        .accessibilityLabel(label)
        .accessibilityValue(enabled ? state.spoken : "locked")
        .accessibilityAddTraits(state == .all && enabled ? .isSelected : [])
    }

    private var symbol: String {
        switch state {
        case .none: "square"
        case .some: "minus.square.fill"
        case .all: "checkmark.square.fill"
        }
    }
}

extension ModuleFlow.SelectionState {
    /// How VoiceOver reads a checkbox.
    var spoken: String {
        switch self {
        case .none: "not selected"
        case .some: "partly selected"
        case .all: "selected"
        }
    }
}

extension View {
    /// A review column: content clipped to a continuous rounded panel of glass.
    func reviewPanel() -> some View {
        clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .glassSurface(cornerRadius: Metrics.cardRadius, elevation: .raised)
    }
}
