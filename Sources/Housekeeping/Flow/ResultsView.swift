import HousekeepingCore
import SwiftUI

/// The hero total in the page header, then one stat tile per group. Cards scroll under the header.
struct ResultsView: View {
    @Environment(AppModel.self) private var model
    let flow: ModuleFlow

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
                EmptyStateView(symbol: "checkmark.seal", tint: Palette.mint, title: "Nothing to clean",
                               message: "This Mac is already tidy. Scan again whenever you like.")
            } else {
                ScrollView {
                    VStack(spacing: Metrics.gap) {
                        if needsFDA { PermissionBanner() }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Metrics.gap)],
                                  spacing: Metrics.gap) {
                            ForEach(Array(nonEmptyGroups.enumerated()), id: \.element.id) { index, group in
                                GroupCard(flow: flow, group: group, categories: result.categories(in: group))
                                    .staggeredAppear(index)
                            }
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
        .pageHeader { header(result) }
        .pageFooter { footer(result) }
        // ⌘⌫ (M26 D10): the same confirm sheet as the Clean button.
        .focusedSceneValue(\.trashCommand, ScreenCommand(title: "Move Selected to Trash", enabled: flow.selectedCount > 0) {
            flow.requestTrash(flow.selectedItems)
        })
    }

    private func header(_ result: ModuleResult) -> some View {
        let hasSelection = flow.selectedCount > 0
        let style = flow.style ?? ModuleStyle.of(flow.module)
        return PageHeader(subtitle: "\(Format.bytes(flow.selectedSize)) selected for cleanup · the rest is listed for your review",
                          accent: style.accent, eyebrow: (style.symbol, style.title)) {
            if result.allItems.isEmpty {
                Text("Nothing found").font(TypeScale.display)
            } else {
                CountingBytes(bytes: result.totalSize, suffix: " found").font(TypeScale.display)
            }
        } actions: {
            Button("Review All") { flow.review() }
                .buttonStyle(SecondaryButtonStyle())
            Button("Clean \(Format.bytes(flow.selectedSize))") { flow.requestTrash(flow.selectedItems) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!hasSelection)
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
            Button {
                flow.startScan()
            } label: {
                Label("Scan Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(LinkButtonStyle())
            .font(TypeScale.caption.weight(.medium))
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, Metrics.control)
    }
}

/// One group: total, what it is, one chip, and one action (Clean what's preselected, or Review). Clicking the card
/// opens its review.
private struct GroupCard: View {
    let flow: ModuleFlow
    let group: CategoryGroup
    let categories: [CategoryResult]

    var body: some View {
        let items = categories.flatMap(\.items)
        let total = items.reduce(Int64(0)) { $0 + $1.allocatedSize }
        let selected = items.filter { flow.isSelected($0) }
        let accent = (flow.style ?? ModuleStyle.of(flow.module)).accent

        StatTile(symbol: group.symbol, title: group.title, value: .bytes(total), detail: group.summary, accent: accent,
                 onOpen: { flow.review(group: group) }, openLabel: "Review \(group.title), \(Format.items(items.count))") {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.compact) {
                chip(items: items, selected: selected)
                Spacer(minLength: 8)
                if selected.isEmpty {
                    Button("Review") { flow.review(group: group) }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityLabel("Review \(group.title)")
                } else {
                    Button("Clean \(Format.bytes(selected.reduce(0) { $0 + $1.allocatedSize }))") {
                        flow.requestTrash(selected)
                    }
                    .buttonStyle(SecondaryButtonStyle()) // amber is for the one page action in the header (M22 P2-6)
                    .accessibilityLabel("Clean \(Format.bytes(selected.reduce(0) { $0 + $1.allocatedSize })) from \(group.title)")
                }
            }
        }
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
                Text("macOS protects Mail, the Trash and some app data. Allow Housekeeper in System Settings, then scan again.")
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
