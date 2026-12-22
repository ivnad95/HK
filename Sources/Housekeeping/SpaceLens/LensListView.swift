import HousekeepingCore
import SwiftUI

/// The current folder's contents as a sorted list, next to the map (inside a glass panel), with the disk's usage
/// as the panel's footer.
struct LensListView: View {
    @Bindable var model: SpaceLensModel
    let tree: SpaceTree
    var mode: LensMapMode = .allFiles
    var candidates: LensCandidateIndex = .empty
    @Namespace private var hoverHighlight
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @State private var focusedID: Int32?
    @State private var keyboardFocus = false
    @FocusState private var listFocused: Bool

    /// Rows past this index appear without the spring-in, so scrolling stays calm.
    private static let staggeredRows = 12

    var body: some View {
        let allNodes = model.sortedChildren(of: model.current)
        let nodes: [SpaceNode] = if mode == .cleanupCandidates {
            allNodes.filter { candidates.contains(under: tree.url(of: $0.id).path) }
        } else {
            allNodes
        }
        let largest = max(1, nodes.map(\.size).max() ?? 1)
        VStack(spacing: 0) {
            HStack(spacing: Metrics.compact) {
                SectionCaption(mode == .cleanupCandidates ? "Cleanup candidates here" : "In this folder")
                Badge(text: nodes.count.formatted())
                    .accessibilityLabel(Format.items(nodes.count))
                Spacer()
                SortMenu(sort: $model.listSort)
            }
            .padding(.leading, Metrics.header)
            .padding(.trailing, Metrics.inner)
            .padding(.top, Metrics.gap)
            .padding(.bottom, Metrics.compact)
            Group {
                if nodes.isEmpty && mode == .cleanupCandidates && !allNodes.isEmpty {
                    ModuleEmptyState(symbol: "line.3.horizontal.decrease.circle", tint: Palette.lagoon,
                                     title: "No cleanup candidates here", count: "0 shown",
                                     message: "Switch to All files to see everything in this folder, or run Reclaim to refresh candidates.")
                } else if nodes.isEmpty {
                    emptyState(tree[model.current].status)
                } else {
                    GeometryReader { geometry in
                        ScrollViewReader { scrollProxy in
                            ScrollView {
                                LazyVStack(spacing: Metrics.pair) {
                                    ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                                        Group {
                                            LensListRow(model: model, node: node, fraction: Double(node.size) / Double(largest),
                                                        highlight: hoverHighlight,
                                                        isKeyboardFocused: listFocused && keyboardFocus && focusedID == node.id,
                                                        onSingleTap: {
                                                            keyboardFocus = false
                                                            listFocused = true
                                                            if focusedID != node.id { focusedID = node.id }
                                                            if model.hovered != node.id {
                                                                Motion.perform(reduceMotion, Motion.snappy) { model.hovered = node.id }
                                                            }
                                                        })
                                            if node.kind == .smallerFiles, model.isExpanded(node) {
                                                SmallFileRows(model: model, group: node.id)
                                                    .transition(.blurFade)
                                            }
                                        }
                                        .id(node.id)
                                        .modifier(RowEntrance(index: index, limit: Self.staggeredRows))
                                    }
                                }
                                .padding(.horizontal, Metrics.compact)
                                .padding(.bottom, Metrics.compact)
                                .animation(reduceMotion ? nil : Motion.spring, value: model.groupExpansion)
                                .animation(reduceMotion ? nil : Motion.spring, value: model.listSort)
                            }
#if HOUSEKEEPER_DEV
                            .defaultScrollAnchor(Autopilot.scrollToEnd ? .bottom : .top)
#endif
                            .focusable()
                            .focused($listFocused)
                            .focusEffectDisabled()
                            .onKeyPress(.upArrow) { moveFocus(by: -1, in: nodes, scrollProxy: scrollProxy) }
                            .onKeyPress(.downArrow) { moveFocus(by: 1, in: nodes, scrollProxy: scrollProxy) }
                            .onKeyPress(.space) { toggleFocused(in: nodes) }
                            .onKeyPress(.return) { openOrToggleFocused(in: nodes) }
                            .onKeyPress(.rightArrow) { openFocused(in: nodes) }
                            .onKeyPress(.leftArrow) { goBackFromKeyboard() }
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                        }
                    }
                }
            }
            .frame(minHeight: 0, maxHeight: .infinity)
            .layoutPriority(1)
            if let usage = model.usage {
                Rectangle().fill(Palette.cream.opacity(0.08)).frame(height: 0.5)
                VolumeUsageBar(usage: usage, scanned: tree.root.size, scannedName: model.scannedTarget?.name ?? "This scan")
                    .padding(.horizontal, Metrics.section)
                    .padding(.top, Metrics.inner)
                    .padding(.bottom, Metrics.gap)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: model.current) { old, new in
            guard old != new else { return }
            if focusedID != nil { focusedID = nil }
        }
    }
    private func moveFocus(by delta: Int, in nodes: [SpaceNode], scrollProxy: ScrollViewProxy) -> KeyPress.Result {
        guard !nodes.isEmpty else { return .ignored }
        keyboardFocus = true
        let currentIndex = focusedID.flatMap { id in nodes.firstIndex(where: { $0.id == id }) }
        let nextIndex: Int
        if let currentIndex {
            nextIndex = min(max(currentIndex + delta, 0), nodes.count - 1)
        } else {
            nextIndex = delta > 0 ? 0 : nodes.count - 1
        }
        let nextID = nodes[nextIndex].id
        guard focusedID != nextID else { return .handled }
        focusedID = nextID
        if model.hovered != nextID {
            Motion.perform(reduceMotion, Motion.snappy) { model.hovered = nextID }
        }
        Motion.perform(reduceMotion, Motion.snappy) {
            scrollProxy.scrollTo(nextID, anchor: .center)
        }
        return .handled
    }

    private func toggleFocused(in nodes: [SpaceNode]) -> KeyPress.Result {
        guard let id = focusedID ?? nodes.first?.id,
              let node = nodes.first(where: { $0.id == id }) else { return .ignored }
        if model.protection(of: node.id) == nil {
            Motion.perform(reduceMotion, Motion.snappy) { model.toggle(node.id) }
            return .handled
        }
        return .ignored
    }

    private func openFocused(in nodes: [SpaceNode]) -> KeyPress.Result {
        guard let id = focusedID, let node = nodes.first(where: { $0.id == id }) else { return .ignored }
        if node.isDirectory, node.status == .complete {
            model.open(node.id)
            return .handled
        }
        if node.kind == .smallerFiles {
            model.toggleExpanded(node)
            return .handled
        }
        return .ignored
    }

    private func openOrToggleFocused(in nodes: [SpaceNode]) -> KeyPress.Result {
        if openFocused(in: nodes) == .handled { return .handled }
        return toggleFocused(in: nodes)
    }

    private func goBackFromKeyboard() -> KeyPress.Result {
        guard model.canGoBack else { return .ignored }
        model.goBack()
        return .handled
    }

    /// "0 items" with the reason (the map next to it carries the Full Disk Access link, if any).
    private func emptyState(_ status: SpaceNode.Status) -> some View {
        let (title, message): (String, String) = switch status {
        case .complete: ("This folder is empty", "Nothing in here takes space.")
        case .unreadable: ("Nothing to list", "Its contents couldn't be read. The map explains why.")
        case .notScanned: ("Nothing to list", "The scan was stopped before it reached this folder.")
        }
        return ModuleEmptyState(symbol: status == .complete ? "tray" : "lock", tint: Palette.tertiary, title: title,
                                count: "0 items", message: message)
    }
}

/// Springs the first rows in when a folder opens; later rows just appear.
private struct RowEntrance: ViewModifier {
    let index: Int
    let limit: Int

    func body(content: Content) -> some View {
        if index < limit { content.staggeredAppear(index) } else { content }
    }
}

/// Size, Name or Date, as a quiet capsule inside the panel (not another layer of glass).
private struct SortMenu: View {
    @Binding var sort: SpaceLensModel.ListSort
    @State private var hovering = false

    var body: some View {
        Menu {
            Picker("Sort by", selection: $sort) {
                ForEach(SpaceLensModel.ListSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down").font(TypeScale.glyph)
                Text(sort.rawValue)
            }
            .font(TypeScale.label)
            .foregroundStyle(hovering ? Palette.cream : Palette.secondary)
            .padding(.horizontal, Metrics.control)
            .padding(.vertical, Metrics.tight)
            .background(Capsule().fill(hovering ? Palette.hoverStrong : Palette.hover))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
        .accessibilityLabel("Sort list")
        .accessibilityValue(sort.rawValue)
    }
}

/// The names behind an "N small files" row, read live and shown for information only.
private struct SmallFileRows: View {
    let model: SpaceLensModel
    let group: Int32

    var body: some View {
        let files = model.smallFiles(in: group)
        VStack(alignment: .leading, spacing: 1) {
            ForEach(files, id: \.name) { file in
                HStack(spacing: Metrics.compact) {
                    Image(systemName: file.isSymlink ? "arrow.turn.up.right" : "doc")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.tertiary)
                        .frame(width: 18)
                        .accessibilityLabel(file.isSymlink ? "Link" : "")
                        .accessibilityHidden(!file.isSymlink)
                    Text(file.name)
                        .font(TypeScale.label.weight(.regular))
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(Format.bytes(file.allocatedSize))
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.tertiary)
                        .monospacedDigit()
                }
                .padding(.leading, 38)
                .padding(.trailing, Metrics.block)
                .padding(.vertical, 3)
                .accessibilityElement(children: .combine)
            }
            Text(files.isEmpty ? "These files are no longer there." : "Listed for information. Select the folder, or reveal it in Finder to pick single files.")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.tertiary)
                .padding(.leading, 38)
                .padding(.trailing, Metrics.inner)
                .padding(.vertical, Metrics.tight)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Metrics.tight)
        .background(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous).fill(Palette.cream.opacity(0.04)))
    }
}

private struct LensListRow: View {
    let model: SpaceLensModel
    let node: SpaceNode
    let fraction: Double
    let highlight: Namespace.ID
    let isKeyboardFocused: Bool
    let onSingleTap: () -> Void
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let protection = model.protection(of: node.id)
        let covered = model.isCovered(node.id)
        let direct = model.selection.contains(node.id)
        let highlighted = model.hover.isHovered(node.id) // M26 P17: this row's flag, not every row's
        let tint = node.kind == .file ? LensColors.file : node.kind == .smallerFiles ? IconTile.neutral : LensColors.accent
        ListRow(title: node.displayName, subtitle: detail, icon: .tile(LensColors.symbol(for: node), tint), iconSize: 26,
                selected: covered, accent: Palette.amber, titleTruncation: .middle) {
            selectionControl(protection: protection, covered: covered, direct: direct)
                .frame(width: 24)
        } trailing: {
            VStack(alignment: .trailing, spacing: 5) {
                Text(Format.bytes(node.size))
                    .font(TypeScale.rowDetail)
                    .monospacedDigit()
                    .foregroundStyle(covered ? Palette.cream : Palette.secondary)
                    .lineLimit(1)
                    .fixedSize()
                SizeGauge(fraction: fraction, color: tint == IconTile.neutral ? Palette.cream.opacity(0.6) : tint)
            }
            disclosure(highlighted: highlighted)
        }
        .background {
            if highlighted { LensRowHighlight().matchedGeometryEffect(id: "lens.hover", in: highlight) }
        }
        .overlay {
            if isKeyboardFocused {
                RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                    .strokeBorder(Palette.amber.opacity(contrast == .increased ? 0.95 : 0.65), lineWidth: contrast == .increased ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if node.isDirectory { model.open(node.id) } }
        .onTapGesture(count: 1) { onSingleTap() }
        .onHover { inside in
#if HOUSEKEEPER_DEV
            guard !model.autopilotHoldsHover else { return } // screenshots: the real pointer may rest here
#endif
            Motion.perform(reduceMotion, Motion.snappy) {
                if inside {
                    if model.hovered != node.id { model.hovered = node.id }
                } else if model.hovered == node.id {
                    model.hovered = nil
                }
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: covered)
        .help([node.displayName, protection?.explanation ?? (node.isDirectory ? "Double-click to open" : "")]
            .filter { !$0.isEmpty }.joined(separator: " · "))
        .contextMenu { LensNodeMenu(model: model, node: node, protection: protection) }
        // One element per row: name, kind and size, then the selection state; the buttons become actions.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(node.displayName), \(node.kindLabel), \(Format.bytes(node.size))")
        .accessibilityValue(accessibilityState(protection: protection, covered: covered, direct: direct))
        .accessibilityAddTraits(covered ? .isSelected : [])
        .accessibilityActions {
            if protection == nil || covered, !(covered && !direct) {
                Button(direct ? "Deselect" : "Select") { model.toggle(node.id) }
            }
            if node.isDirectory, node.status == .complete { Button("Open") { model.open(node.id) } }
            if node.kind == .smallerFiles {
                Button(model.isExpanded(node) ? "Hide the small files" : "Show the small files") { model.toggleExpanded(node) }
            }
            Button(node.kind == .smallerFiles ? "Open Folder in Finder" : "Reveal in Finder") { model.reveal(node.id) }
        }
    }

    /// The line under the name: what the folder holds, when a file changed, or why it can't be read.
    private var detail: String {
        switch (node.kind, node.status) {
        case (.directory, .unreadable): return "Couldn't be read"
        case (.directory, .notScanned): return "Not scanned"
        case (.directory, _): return node.fileCount == 1 ? "1 file" : "\(Int(node.fileCount).formatted()) files"
        case (.smallerFiles, _): return "Grouped on the map"
        case (.file, _):
            guard node.modified > 0 else { return "File" }
            return "Modified " + Date(timeIntervalSince1970: TimeInterval(node.modified)).formatted(date: .abbreviated, time: .omitted)
        }
    }

    /// Open a folder, or show the files of a "small files" row.
    @ViewBuilder private func disclosure(highlighted: Bool) -> some View {
        if node.isDirectory, node.status == .complete {
            Button { model.open(node.id) } label: {
                Image(systemName: "chevron.right").font(TypeScale.captionStrong).frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(highlighted ? Palette.cream : Palette.tertiary)
            .accessibilityLabel("Open \(node.name)")
        } else if node.kind == .smallerFiles {
            Button { model.toggleExpanded(node) } label: {
                Image(systemName: "chevron.right")
                    .font(TypeScale.captionStrong)
                    .rotationEffect(.degrees(model.isExpanded(node) ? 90 : 0))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.tertiary)
            .accessibilityLabel(model.isExpanded(node) ? "Hide the small files" : "Show the small files")
        } else {
            Color.clear.frame(width: 24)
        }
    }

    private func accessibilityState(protection: SpaceLensPolicy.Protection?, covered: Bool, direct: Bool) -> String {
        if direct { return "selected" }
        if covered { return "selected with its folder" }
        if let protection { return "locked: \(protection.explanation)" }
        return "not selected"
    }

    @ViewBuilder
    private func selectionControl(protection: SpaceLensPolicy.Protection?, covered: Bool, direct: Bool) -> some View {
        if protection != nil && !covered {
            Image(systemName: node.kind == .smallerFiles ? "minus.circle" : "lock.fill")
                .font(TypeScale.label.weight(.regular))
                .foregroundStyle(Palette.tertiary)
                .accessibilityLabel("Can't be selected")
        } else {
            Button { model.toggle(node.id) } label: {
                Image(systemName: covered ? "checkmark.circle.fill" : "circle")
                    .font(TypeScale.lead)
                    .foregroundStyle(covered ? Palette.amber.opacity(direct ? 1 : 0.5) : Palette.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: direct)
                    .symbolEffectsRemoved(reduceMotion)
                    .frame(width: 24, height: 24) // hit target (M22 HT-1)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(covered && !direct)
            .accessibilityLabel(direct ? "Deselect \(node.name)" : "Select \(node.name)")
        }
    }
}

/// The row's share of the largest item, as a short gauge under its size.
private struct SizeGauge: View {
    let fraction: Double
    let color: Color

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Palette.cream.opacity(0.08))
            LensSizeBar(fraction: fraction, color: color)
        }
        .frame(width: 52, height: 3)
    }
}
