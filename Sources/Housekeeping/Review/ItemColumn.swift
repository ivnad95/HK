import AppKit
import HousekeepingCore
import SwiftUI

/// Third column: the focused category's explanation and its items, grouped by owning app or by project.
struct ItemColumn: View {
    private enum GroupMode: String, Hashable { case byProject, byApp }

    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion
    let flow: ModuleFlow
    @State private var groupOverrides: [String: GroupMode] = [:]

    var body: some View {
        ZStack {
            if let category = flow.focusedCategory {
                VStack(alignment: .leading, spacing: 0) {
                    header(category)
                    Rectangle().fill(Palette.cream.opacity(0.08)).frame(height: 1).padding(.horizontal, Metrics.gap)
                        .accessibilityHidden(true)
                    let items = flow.visibleItems(of: category)
                    if items.isEmpty {
                        emptyState(category)
                    } else if category.items.contains(where: { $0.project != nil }), groupMode(for: category) == .byProject {
                        projectList(items)
                    } else {
                        list(items)
                    }
                }
                .id(category.id) // M24: a new category settles in like a screen change
                .transition(.blurFade)
            } else {
                EmptyStateView(symbol: "tray", tint: Palette.tertiary, title: "Nothing here", message: "")
                    .transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: flow.focusedCategoryID)
    }

    private func groupMode(for category: CategoryResult) -> GroupMode {
        if let override = groupOverrides[category.id] { return override }
        return category.id == CleanupCatalog.projectDependencies.id ? .byProject : .byApp
    }

    private func groupModeBinding(for category: CategoryResult) -> Binding<GroupMode> {
        Binding(
            get: { groupMode(for: category) },
            set: { groupOverrides[category.id] = $0 }
        )
    }

    private func header(_ category: CategoryResult) -> some View {
        VStack(alignment: .leading, spacing: Metrics.control) {
            HStack(spacing: Metrics.inner) {
                IconTile(symbol: category.info.symbol, accent: (flow.style ?? ModuleStyle.of(flow.module)).accent, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(category.info.title).font(TypeScale.columnTitle).accessibilityAddTraits(.isHeader)
                    Text(category.items.isEmpty ? "None" : "\(Format.bytes(category.totalSize)) · \(Format.items(category.items.count))")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.tertiary)
                        .monospacedDigit()
                        .rollingNumber(Double(category.totalSize)) // fills in while a slow category measures
                }
                if category.items.contains(where: { $0.project != nil }) {
                    Spacer(minLength: Metrics.control)
                    Picker("Group by", selection: groupModeBinding(for: category)) {
                        Text("By Project").tag(GroupMode.byProject)
                        Text("By App").tag(GroupMode.byApp)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .accessibilityLabel("Group items")
                }
            }
            Text(category.info.explanation)
                .font(TypeScale.body)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if hasChips(category) {
                HStack(spacing: Metrics.inset) {
                    if let need = category.needsPermission { StatusChip(need: need) }
                    if !category.info.actionable { Chip(text: "List only", symbol: "eye") }
                    if category.unreadableCount > 0 {
                        Chip(text: "\(category.unreadableCount) folders couldn't be read", symbol: "questionmark.folder")
                    }
                    if let note = category.note { Chip(text: note, symbol: "info.circle") }
                    if category.isMeasuring { Chip(text: "Still measuring", symbol: "hourglass", working: true) }
                }
            }
            if category.needsPermission == .fullDiskAccess {
                Button("Open Full Disk Access Settings") { model.openFullDiskAccessSettings() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(.horizontal, Metrics.header)
        .padding(.top, Metrics.section)
        .padding(.bottom, Metrics.gap)
    }

    private func hasChips(_ category: CategoryResult) -> Bool {
        category.needsPermission != nil || !category.info.actionable || category.unreadableCount > 0 || category.note != nil
            || category.isMeasuring
    }

    @ViewBuilder private func emptyState(_ category: CategoryResult) -> some View {
        if !flow.search.isEmpty {
            EmptyStateView(symbol: "magnifyingglass", tint: Palette.tertiary, title: "No matches",
                           message: "No items match \u{201C}\(flow.search)\u{201D}.")
        } else if category.isMeasuring {
            EmptyStateView(symbol: "hourglass", tint: Palette.tertiary, title: "Still measuring",
                           message: "This one holds many files. It fills in by itself in a moment.", working: true)
        } else if category.needsPermission == .fullDiskAccess {
            EmptyStateView(symbol: "lock.shield", tint: Palette.warning, title: "Needs Full Disk Access",
                           message: "macOS hasn't let HouseKeeper read this location yet.")
        } else {
            EmptyStateView(symbol: "checkmark.circle", tint: Palette.mint, title: "0 items",
                           message: "Nothing was found here on this Mac.")
        }
    }

    private func list(_ items: [ScanItem]) -> some View {
        let sections = Self.sections(items, sort: flow.sort)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(sections, id: \.owner) { section in
                    Section {
                        ForEach(section.items) { item in ItemRow(flow: flow, item: item).padding(.horizontal, Metrics.compact) }
                    } header: {
                        if sections.count > 1 || section.owner != Self.otherOwner {
                            OwnerHeader(flow: flow, owner: section.owner, items: section.items)
                        }
                    }
                }
            }
            .padding(.top, Metrics.tight)
            .padding(.bottom, Metrics.inner)
        }
    }

    private func projectList(_ items: [ScanItem]) -> some View {
        let index = ProjectReviewIndex(items: items, work: flow.pendingWork, selection: flow.selection)
        let groups = Self.sortedGroups(index.groups, sort: flow.sort)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.items) { item in ItemRow(flow: flow, item: item).padding(.horizontal, Metrics.compact) }
                    } header: {
                        ProjectHeader(flow: flow, group: group, roots: model.roots)
                    }
                }
                if !index.ungrouped.isEmpty {
                    let ownerSections = Self.sections(index.ungrouped, sort: flow.sort)
                    ForEach(ownerSections, id: \.owner) { section in
                        Section {
                            ForEach(section.items) { item in ItemRow(flow: flow, item: item).padding(.horizontal, Metrics.compact) }
                        } header: {
                            if !groups.isEmpty || ownerSections.count > 1 || section.owner != Self.otherOwner {
                                OwnerHeader(flow: flow, owner: section.owner, items: section.items)
                            }
                        }
                    }
                }
            }
            .padding(.top, Metrics.tight)
            .padding(.bottom, Metrics.inner)
        }
    }

    static let otherOwner = "Other"

    static func sortedGroups(_ groups: [ProjectGroup], sort: ModuleFlow.SortKey) -> [ProjectGroup] {
        switch sort {
        case .size: return groups
        case .name: return groups.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .date: return groups.sorted { ($0.lastActivity ?? .distantPast) < ($1.lastActivity ?? .distantPast) }
        }
    }

    static func sections(_ items: [ScanItem], sort: ModuleFlow.SortKey) -> [(owner: String, items: [ScanItem])] {
        let grouped = Dictionary(grouping: items) { $0.ownerName ?? otherOwner }
        let sections = grouped.map { (owner: $0.key, items: $0.value) }
        switch sort {
        case .name:
            return sections.sorted { $0.owner.localizedStandardCompare($1.owner) == .orderedAscending }
        case .size, .date:
            return sections.sorted { lhs, rhs in
                if (lhs.owner == otherOwner) != (rhs.owner == otherOwner) { return rhs.owner == otherOwner }
                return lhs.items.reduce(0) { $0 + $1.allocatedSize } > rhs.items.reduce(0) { $0 + $1.allocatedSize }
            }
        }
    }
}

private struct OwnerHeader: View {
    let flow: ModuleFlow
    let owner: String
    let items: [ScanItem]

    var body: some View {
        HStack(spacing: Metrics.control) {
            TriCheckbox(state: flow.state(of: items), enabled: items.contains(where: \.canTrash),
                        label: "All from \(owner)") { flow.toggleAll(items) }
            if owner == AppIndex.macOSOwner {
                IconTile(symbol: "desktopcomputer", accent: IconTile.neutral, size: 20)
            } else {
                AppIconView(bundleID: items.first?.ownerBundleID, fallback: "cube", size: 20)
            }
            Text(owner).font(TypeScale.rowTitle).lineLimit(1)
            Badge(text: "\(items.count)")
            Spacer()
            Text(Format.bytes(items.reduce(0) { $0 + $1.allocatedSize }))
                .font(TypeScale.rowTitle)
                .monospacedDigit()
        }
        .padding(.horizontal, Metrics.header)
        .padding(.vertical, Metrics.compact)
        .background { SectionHeaderBackground() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(owner)
        .accessibilityValue("\(Format.items(items.count)), \(Format.bytes(items.reduce(0) { $0 + $1.allocatedSize })), "
                            + (items.contains(where: \.canTrash) ? flow.state(of: items).spoken : "list only"))
        .accessibilityAddTraits(.isHeader)
        .accessibilityAction(named: flow.state(of: items) == .none ? "Select all from \(owner)" : "Deselect all from \(owner)") {
            flow.toggleAll(items)
        }
    }
}

private struct ProjectHeader: View {
    let flow: ModuleFlow
    let group: ProjectGroup
    let roots: Roots

    var body: some View {
        let pathText = Format.path(group.path, roots: roots)
        let dateText = Format.date(group.lastActivity)
        HStack(spacing: Metrics.control) {
            TriCheckbox(state: flow.state(of: group.items), enabled: group.items.contains(where: \.canTrash),
                        label: "All from \(group.name)") { flow.toggleAll(group.items) }
            IconTile(symbol: "folder", accent: IconTile.neutral, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Metrics.tight) {
                    Text(group.name).font(TypeScale.rowTitle).lineLimit(1)
                    Badge(text: "\(group.items.count)")
                    if group.isActiveWork {
                        ActiveWorkBadge(reason: group.activeWorkReason)
                    }
                }
                Text(pathText)
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(group.path)
            }
            Spacer(minLength: 6)
            if !dateText.isEmpty {
                Text(dateText)
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Text(Format.bytes(group.totalBytes))
                .font(TypeScale.rowTitle)
                .monospacedDigit()
        }
        .padding(.horizontal, Metrics.header)
        .padding(.vertical, Metrics.compact)
        .background { SectionHeaderBackground() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.name)
        .accessibilityValue(spokenValue(pathText: pathText, dateText: dateText))
        .accessibilityAddTraits(.isHeader)
        .accessibilityAction(named: flow.state(of: group.items) == .none
                             ? "Select all from \(group.name)" : "Deselect all from \(group.name)") {
            flow.toggleAll(group.items)
        }
    }

    private func spokenValue(pathText: String, dateText: String) -> String {
        var parts = [pathText, Format.items(group.items.count), Format.bytes(group.totalBytes)]
        if !dateText.isEmpty { parts.append("last active \(dateText)") }
        if group.isActiveWork { parts.append(group.activeWorkReason ?? "active work") }
        parts.append(group.items.contains(where: \.canTrash) ? flow.state(of: group.items).spoken : "list only")
        return parts.joined(separator: ", ")
    }
}

private struct ActiveWorkBadge: View {
    let reason: String?

    var body: some View {
        Label("Active work", systemImage: "hand.raised.fill")
            .font(TypeScale.micro.weight(.medium))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Palette.warning)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(Palette.warning.opacity(0.14)))
            .help(reason ?? "Active project — not preselected")
    }
}

private struct SectionHeaderBackground: View {
    var body: some View {
        // Pinned: rows pass under it, softened by a short fade at its lower edge.
        Rectangle().fill(.ultraThinMaterial)
            .overlay(Palette.backgroundTop.opacity(0.75))
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.92),
                                         .init(color: .black.opacity(0.0), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
    }
}

/// App icon by bundle ID (loaded off the main thread and cached, M26 P21), or an SF Symbol when the app isn't installed.
struct AppIconView: View {
    let bundleID: String?
    let fallback: String
    let size: CGFloat

    var body: some View {
        AsyncAppIcon(source: .bundleID(bundleID ?? ""), size: size, fallback: fallback)
    }
}
