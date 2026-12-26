import HousekeepingCore
import SwiftUI

/// The hero total in the page header, then one stat tile per group. Cards scroll under the header.
struct ResultsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion
    let flow: ModuleFlow
    @State private var focusedGroupID: String?

    var body: some View {
        if let result = flow.result {
            content(result)
        }
    }

    @ViewBuilder private func content(_ result: ModuleResult) -> some View {
        let needsFDA = result.categories.contains { $0.needsPermission == .fullDiskAccess }
        let nonEmptyGroups = result.groups.filter { group in
            result.categories(in: group).contains { !$0.items.isEmpty || $0.needsPermission != nil || $0.isMeasuring }
        }
        Group {
            if result.allItems.isEmpty && !needsFDA && !result.isPartial { // zero-byte leftovers still count (M22 D13)
                EmptyStateView(symbol: "checkmark.seal", tint: Palette.mint, title: "Nothing to review in this scan",
                               message: "An empty result can be a good result: no items matched in the folders this scan could read. Some locations need Full Disk Access, and other categories only appear after a deeper scan.")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: Metrics.gap) {
                            if needsFDA { PermissionBanner() }
                            if !result.allItems.isEmpty {
                                ViewThatFits(in: .horizontal) {
                                    HStack(alignment: .top, spacing: Metrics.gap) {
                                        OpticalResultSummary(total: result.totalSize, selected: flow.selectedMovableSize,
                                                            accent: Palette.freeAction, held: flow.readiness.heldSize)
                                            .frame(minWidth: 270, idealWidth: 320, maxWidth: 380)
                                        groupList(result, groups: nonEmptyGroups, proxy: proxy)
                                            .frame(minWidth: 330, maxWidth: .infinity)
                                    }
                                    VStack(spacing: Metrics.gap) {
                                        OpticalResultSummary(total: result.totalSize, selected: flow.selectedMovableSize,
                                                             accent: Palette.freeAction, held: flow.readiness.heldSize)
                                        groupList(result, groups: nonEmptyGroups, proxy: proxy)
                                    }
                                }
                            } else {
                                groupList(result, groups: nonEmptyGroups, proxy: proxy)
                            }
                        }
                        .padding(.horizontal, Metrics.page)
                        .padding(.top, Metrics.header) // the header's fade ends here
                        .padding(.bottom, Metrics.section)
                    }
#if HOUSEKEEPER_DEV
                    .defaultScrollAnchor(Autopilot.scrollToEnd ? .bottom : .top)
#else
                    .defaultScrollAnchor(.top)
#endif
                }
            }
        }
        .pageHeader { header(result) }
        .pageFooter { footer(result) }
        // ⌘⌫ (M26 D10): the same confirm sheet as the Clean button.
        .focusedSceneValue(\.trashCommand, ScreenCommand(title: "Move Selected to \(TrashWording.name)", enabled: flow.selectedCount > 0) {
            flow.requestTrash(flow.selectedItems)
        })
    }

    private func groupList(_ result: ModuleResult, groups: [CategoryGroup], proxy: ScrollViewProxy) -> some View {
        let palette: [Color] = [Palette.pool, Palette.turquoise, Palette.amber, Palette.mint, Color(hex: 0x5D8B92)]
        let segments = groups.enumerated().map { idx, group in
            let bytes = result.categories(in: group).reduce(Int64(0)) { $0 + $1.totalSize }
            return SegmentedResultBar.Segment(id: group.id, title: group.title, bytes: bytes, tint: palette[idx % palette.count])
        }
        return VStack(alignment: .leading, spacing: Metrics.compact) {
            SegmentedResultBar(segments: segments, totalBytes: result.totalSize, selectedID: focusedGroupID) { groupID in
                Motion.perform(reduceMotion, Motion.snappy) {
                    if focusedGroupID == groupID {
                        focusedGroupID = nil
                    } else {
                        focusedGroupID = groupID
                        flow.focusedGroupID = groupID
                        proxy.scrollTo(groupID, anchor: .center)
                    }
                }
            }
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                let isFocused = focusedGroupID == group.id
                GroupCard(
                    flow: flow,
                    group: group,
                    categories: result.categories(in: group),
                    isExpanded: isFocused,
                    isFocused: isFocused
                ) {
                    Motion.perform(reduceMotion, Motion.snappy) {
                        focusedGroupID = isFocused ? nil : group.id
                        if !isFocused { flow.focusedGroupID = group.id }
                    }
                }
                .id(group.id)
                .staggeredAppear(index)
                if index < groups.count - 1 { Divider().opacity(0.28) }
            }
        }
        .padding(Metrics.inner)
        .glassSurface(cornerRadius: 24, tint: Palette.auroraWarm.opacity(0.09))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Scan categories")
    }

    private func header(_ result: ModuleResult) -> some View {
        let style = flow.style ?? ModuleStyle.of(flow.module)
        let held = flow.readiness.heldCount
        let subtitle = "\(Format.bytes(flow.selectedMovableSize)) estimated movable"
            + (held > 0 ? " · \(Format.items(held)) selected won't move as is" : "")
            + " · the rest is listed for your review"
        return PageHeader(subtitle: subtitle,
                          accent: style.accent, eyebrow: (style.symbol, style.title)) {
            if result.allItems.isEmpty {
                Text("Nothing found").font(TypeScale.display)
            } else {
                Text("Scan Results").font(TypeScale.display).tracking(-0.5)
            }
        } actions: {
            Button("Review All") { flow.review() }
                .buttonStyle(SecondaryButtonStyle())
            Text("\(Format.bytes(result.totalSize)) found")
                .font(TypeScale.bodyStrong).monospacedDigit().foregroundStyle(Palette.secondary)
        }
    }

    private func footer(_ result: ModuleResult) -> some View {
        HStack {
            let seconds = result.finishedAt.timeIntervalSince(result.startedAt)
            let duration = seconds < 0.1 ? "under 0.1 s" : "\(seconds.formatted(.number.precision(.fractionLength(1)))) s"
            HStack(spacing: 0) {
                if result.isPartial {
                    Text("Still measuring large folders").workingText()
                } else {
                    Text("Scanned in \(duration)")
                }
                Text(" · nothing changes until you confirm")
            }
            .accessibilityElement(children: .combine)
            .font(TypeScale.caption)
            .foregroundStyle(Palette.tertiary)
            Spacer()
            ReplaceScanButton(title: "Scan Again", symbol: "arrow.clockwise",
                              needsConfirmation: !result.allItems.isEmpty) { flow.startScan() }
            .buttonStyle(SecondaryButtonStyle())
            Button {
                flow.requestTrash(flow.selectedItems)
            } label: {
                // The figure promised is what can move as it is; items the pre-check holds are listed in the sheet.
                Label(flow.selectedMovableCount > 0
                      ? "Review Selected (\(Format.bytes(flow.selectedMovableSize)) est.)"
                      : "Review Selected", systemImage: "trash")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(flow.selectedCount == 0)
            .accessibilityHint("Opens confirmation before moving files to the \(TrashWording.name)")
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, Metrics.control)
    }
}

/// One group: total, what it is, one chip, and one action (Clean what's preselected, or Review). Clicking the card
/// opens its review; clicking a segment in `SegmentedResultBar` or the disclosure pill expands categories inline.
private struct GroupCard: View {
    let flow: ModuleFlow
    let group: CategoryGroup
    let categories: [CategoryResult]
    var isExpanded = false
    var isFocused = false
    var onToggleExpand: () -> Void = {}

    var body: some View {
        let items = categories.flatMap(\.items)
        let total = items.reduce(Int64(0)) { $0 + $1.allocatedSize }
        let selected = items.filter { flow.isSelected($0) }
        let accent = (flow.style ?? ModuleStyle.of(flow.module)).accent
        let visibleCategories = categories.filter { !$0.items.isEmpty || $0.needsPermission != nil || $0.isMeasuring }

        return VStack(alignment: .leading, spacing: Metrics.inset) {
            Button {
                flow.review(group: group)
            } label: {
                HStack(spacing: Metrics.control) {
                    Image(systemName: selected.isEmpty ? "square" :
                          selected.count == items.count ? "checkmark.square.fill" : "minus.square.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(selected.isEmpty ? Palette.secondary : Palette.freeAction)
                        .accessibilityHidden(true)
                    IconTile(symbol: group.symbol, accent: accent, size: 36, prominent: true)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title).font(TypeScale.bodyStrong).foregroundStyle(Palette.cream)
                        Text(group.summary).font(TypeScale.caption).foregroundStyle(Palette.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: Metrics.inset)
                    Text(Format.bytes(total)).font(TypeScale.bodyStrong).monospacedDigit()
                        .fixedSize()
                    Image(systemName: "chevron.right").foregroundStyle(Palette.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Review \(group.title), \(Format.bytes(total)), \(selected.count) selected")
            HStack(spacing: Metrics.inset) {
                chip(items: items, selected: selected)
                if !visibleCategories.isEmpty {
                    Button {
                        onToggleExpand()
                    } label: {
                        Label(isExpanded ? "Hide categories" : visibleCategories.count == 1 ? "1 category" : "\(visibleCategories.count) categories",
                              systemImage: isExpanded ? "chevron.up" : "chevron.down")
                            .font(TypeScale.caption.weight(.medium))
                            .foregroundStyle(isExpanded ? Palette.cream : Palette.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, Metrics.tight)
                            .background(Capsule().fill(isExpanded ? Palette.pool.opacity(0.20) : Palette.cream.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded ? "Collapse \(group.title) categories" : "Expand \(group.title) categories")
                }
                Spacer(minLength: 0)
                if !selected.isEmpty {
                    Button("Review \(Format.bytes(selected.reduce(0) { $0 + $1.allocatedSize })) selected") {
                        flow.requestTrash(selected)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityLabel("Clean selected files from \(group.title)")
                }
            }
            if isExpanded && !visibleCategories.isEmpty {
                VStack(spacing: Metrics.tight) {
                    ForEach(visibleCategories) { category in
                        categoryRow(category)
                    }
                }
                .padding(Metrics.compact)
                .background(
                    RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous)
                        .fill(Palette.backgroundInk.opacity(0.45))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous)
                        .strokeBorder(Palette.cream.opacity(0.10), lineWidth: 0.75)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, isFocused ? Metrics.compact : 0)
        .padding(.vertical, Metrics.inset)
        .background {
            if isFocused {
                RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)
                    .fill(Palette.pool.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)
                            .strokeBorder(Palette.pool.opacity(0.42), lineWidth: 1)
                    )
            }
        }
    }

    private func categoryRow(_ category: CategoryResult) -> some View {
        let catState = flow.state(ofCategory: category)
        let actionable = flow.hasActionable(category)
        return HStack(spacing: Metrics.compact) {
            if actionable {
                Button {
                    flow.toggleAll(category.items)
                } label: {
                    Image(systemName: catState == .none ? "square" :
                          catState == .all ? "checkmark.square.fill" : "minus.square.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(catState == .none ? Palette.secondary : Palette.pool)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle \(category.info.title)")
            } else {
                Image(systemName: "eye")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.tertiary)
                    .accessibilityHidden(true)
            }
            Button {
                flow.review(group: group)
                flow.focusedCategoryID = category.id
            } label: {
                HStack(spacing: Metrics.compact) {
                    Image(systemName: category.info.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.amber)
                        .frame(width: 16)
                    Text(category.info.title)
                        .font(TypeScale.captionStrong)
                        .foregroundStyle(Palette.cream)
                        .lineLimit(1)
                    if let need = category.needsPermission {
                        StatusChip(need: need)
                    } else if category.isMeasuring {
                        Chip(text: "Measuring…", symbol: "hourglass", working: true)
                    } else {
                        Text(Format.items(category.items.count))
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.tertiary)
                    }
                    Spacer(minLength: 4)
                    Text(Format.bytes(category.totalSize))
                        .font(TypeScale.captionStrong)
                        .monospacedDigit()
                        .foregroundStyle(Palette.cream)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Review \(category.info.title), \(Format.bytes(category.totalSize))")
        }
        .padding(.horizontal, Metrics.compact)
        .padding(.vertical, 5)
    }

    /// The one chip: what needs attention first, otherwise how many items there are.
    @ViewBuilder private func chip(items: [ScanItem], selected: [ScanItem]) -> some View {
        let actionable = items.contains(where: \.canTrash)
        if categories.contains(where: \.isMeasuring) {
            Chip(text: "Measuring…", symbol: "hourglass", working: true)
        } else if let need = categories.compactMap(\.needsPermission).first {
            StatusChip(need: need)
        } else if !actionable && !items.isEmpty {
            Chip(text: "List only", symbol: "eye")
        } else if actionable && selected.isEmpty && !items.isEmpty {
            Chip(text: "Review first", symbol: "hand.raised")
        } else if !items.isEmpty {
            Chip(text: Format.items(items.count), symbol: "doc.on.doc")
        }
    }
}

struct Chip: View {
    let text: String
    let symbol: String
    var tint: Color = Palette.secondary
    /// A working label ("Measuring…"): the light sweep runs while the chip is shown (M25).
    var working = false
    var body: some View {
        Group {
            if working { Label(text, systemImage: symbol).workingText() } else { Label(text, systemImage: symbol) }
        }
            .font(TypeScale.caption.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, Metrics.tight)
            .background(Capsule().fill(tint.opacity(0.12)))
    }
}

struct StatusChip: View {
    let need: PermissionNeed
    var body: some View {
        switch need {
        case .fullDiskAccess: Chip(text: "Needs Full Disk Access", symbol: "lock", tint: Palette.warning)
        case .administrator: Chip(text: "Needs administrator", symbol: "person.badge.key", tint: Palette.secondary)
        }
    }
}

struct PermissionBanner: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: Metrics.gap) {
            IconTile(symbol: "lock.shield", accent: Palette.warning, size: 36)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text("Some places need Full Disk Access").font(TypeScale.headline).accessibilityAddTraits(.isHeader)
                Text("macOS protects Mail, the \(TrashWording.name) and some app data. Allow HouseKeeper in System Settings, then scan again.")
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.secondary)
            }
            Spacer()
            Button("Open System Settings") { model.openFullDiskAccessSettings() }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(Metrics.section)
        .glassSurface(cornerRadius: Metrics.glassRadius, tint: Palette.warning.opacity(0.12))
        .accessibilityElement(children: .contain)
    }
}

struct EmptyStateView: View {
    let symbol: String
    let tint: Color
    let title: String
    let message: String
    /// A working state ("Still measuring"): the title carries the light sweep (M25).
    var working = false
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            IconTile(symbol: symbol, accent: tint, size: 64, prominent: true)
            Group {
                if working { Text(title).workingText() } else { Text(title) }
            }
                .font(TypeScale.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Metrics.header)
            Text(message)
                .font(TypeScale.body)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, Metrics.inset)
                .accessibilityHidden(message.isEmpty)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(Metrics.stateInset)
    }
}
