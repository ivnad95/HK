import HousekeepingCore
import SwiftUI

/// The result screen: the path bar (back/forward and breadcrumb), the page header with the folder's size, the map
/// and the list panel side by side, and the selection bar.
///
/// The map is the landscape tile view (`StorageAtlasLandscapeView`), rendering sculpted smoked-teal optical glass plateaus.
struct SpaceMapScreen: View {
    @Bindable var model: SpaceLensModel
    @Environment(AppModel.self) private var app
    @State private var confirmRestart: RestartKind?
    @State private var mapMode: LensMapMode = .allFiles
    @State private var candidates = LensCandidateIndex.empty

    enum RestartKind: Identifiable {
        case rescan, newScan
        var id: Self { self }
    }

    var body: some View {
        if let tree = model.tree {
            VStack(spacing: 0) {
                LensPathBar(model: model, tree: tree)
                    .padding(.horizontal, Metrics.section)
                    .padding(.top, Metrics.tight)
                    .padding(.bottom, -Metrics.inset) // the header's own top padding sits under it
                header(tree)
                    .padding(.horizontal, -Metrics.page + Metrics.section) // the panels sit 12 pt from the edge; text lines up inside
                if tree.stats.privacyDenied > 0, tree.stats.rootError != EPERM { // else the map shows the access state
                    PermissionBanner()
                        .padding(.horizontal, Metrics.inner)
                        .padding(.bottom, Metrics.inner)
                }
                modeBar
                GeometryReader { geometry in
                    let narrow = geometry.size.width < 760
                    let layout = narrow ? AnyLayout(VStackLayout(spacing: Metrics.inner)) : AnyLayout(HStackLayout(spacing: Metrics.inner))
                    layout {
                        StorageAtlasLandscapeView(model: model, tree: tree, mode: mapMode, candidates: candidates)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        VStack(spacing: Metrics.tight) {
                            LensListView(model: model, tree: tree, mode: mapMode, candidates: candidates)
                                .frame(minHeight: 0, maxHeight: .infinity)
                            inspectorActions(tree)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(width: narrow ? nil : min(350, geometry.size.width * 0.36), height: narrow ? max(180, geometry.size.height * 0.42) : geometry.size.height)
                        .reviewPanel()
                    }
                }
                .padding(.horizontal, Metrics.inner)
                LensSelectionBar(model: model, tree: tree)
                    .padding(.horizontal, Metrics.inner)
                    .padding(.top, Metrics.inner)
                    .padding(.bottom, Metrics.inner)
            }
            .task(id: candidateKey) {
                let paths = app.flow(.smartCare)?.result?.allItems.map { $0.url.path } ?? []
                candidates = LensCandidateIndex(paths: paths)
            }
            .onChange(of: mapMode) { _, _ in
                // Hidden items must not stay selected: the summary always matches what is visible.
                model.selection.removeAll()
            }
            .confirmationDialog(confirmRestart == .rescan ? "Scan again?" : "Start a new scan?",
                                isPresented: Binding(get: { confirmRestart != nil }, set: { if !$0 { confirmRestart = nil } }),
                                presenting: confirmRestart) { kind in
                Button(kind == .rescan ? "Discard and Scan Again" : "Discard and Choose") {
                    if kind == .rescan, let target = model.scannedTarget { model.startScan(target) } else { model.newScan() }
                }
                Button("Keep These Results", role: .cancel) {}
            } message: { _ in
                Text("The current map and your selection will be discarded. Nothing on disk changes.")
            }
        }
    }

    private var candidateKey: String {
        let result = app.flow(.smartCare)?.result
        return "\(result?.finishedAt.timeIntervalSinceReferenceDate ?? 0)-\(result?.allItems.count ?? 0)"
    }

    /// Explicit mode switch: the full map, or only items found by the latest Reclaim scan.
    private var modeBar: some View {
        let candidateCount = app.flow(.smartCare)?.result?.allItems.count ?? 0
        return HStack(spacing: Metrics.compact) {
            Picker("Map and list show", selection: $mapMode) {
                ForEach(LensMapMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 290)
            .accessibilityLabel("Map and list show")
            if mapMode == .cleanupCandidates {
                Text(candidateCount == 0
                     ? "No Reclaim scan yet. Run a scan in Reclaim to mark cleanup candidates here."
                     : "\(Format.items(candidateCount)) from your last Reclaim scan, shown where they sit in this folder.")
                    .font(TypeScale.caption).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Layout stays in name order; sizes and selection stay live.")
                    .font(TypeScale.caption).foregroundStyle(Palette.tertiary)
            }
            Spacer(minLength: Metrics.compact)
        }
        .padding(.horizontal, Metrics.inner)
        .padding(.bottom, Metrics.tight)
    }

    /// The folder's size as the hero (it rolls as you move), its file count and scan notes, the one status chip,
    /// and the scan actions in a "…" menu.
    private func header(_ tree: SpaceTree) -> some View {
        let node = tree[model.current]
        let name = node.id == SpaceTree.rootID ? (model.scannedTarget?.name ?? node.name) : node.name
        let notes = LensStatus.all(tree, node, isStale: model.isStale, isVolumeDisconnected: model.isVolumeDisconnected)
        return PageHeader(subtitle: subtitle(node, notes: notes.dropFirst()), accent: LensColors.accent) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.control) {
                CountingBytes(bytes: node.size).font(TypeScale.display)
                Text("in \(name)")
                    .font(TypeScale.title)
                    .foregroundStyle(Palette.secondary)
                    .truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
        } actions: {
            if let first = notes.first { LensStatusChip(status: first, model: model, tree: tree) }
            StorageBreakdownButton(model: model, tree: tree)
            Button { confirmRestart = .rescan } label: {
                Label("Scan Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
            moreMenu
        }
    }

    /// "27 files", then whatever notes the chip didn't show.
    private func subtitle(_ node: SpaceNode, notes: ArraySlice<LensStatus>) -> String {
        let files = "\(Int(node.fileCount).formatted()) \(node.fileCount == 1 ? "file" : "files")"
        return ([files] + notes.map(\.text)).joined(separator: " · ")
    }

    private func inspectorActions(_ tree: SpaceTree) -> some View {
        let targetID = model.selection.ids.count == 1 ? (model.selection.ids.first ?? model.current) : model.current
        let target = tree[targetID]
        return HStack(spacing: Metrics.compact) {
            Button("Review & Clean") {
                model.review()
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(model.selectedNodes.isEmpty)

            Button(model.selection.ids.count > 1 ? "Show Current Folder" : "Show Contents") {
                if target.isDirectory && target.id != model.current {
                    model.open(target.id)
                } else {
                    model.reveal(target.id)
                }
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
        }
        .padding(.horizontal, Metrics.inner)
        .padding(.bottom, Metrics.inner)
    }

    private var moreMenu: some View {
        Menu {
            Button("Scan Again") { confirmRestart = .rescan }
            Button("New Scan") { confirmRestart = .newScan }
        } label: {
            Image(systemName: "ellipsis")
                .font(TypeScale.subtitle.weight(.semibold))
                .frame(width: 20, height: 18)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(SecondaryButtonStyle())
        .fixedSize()
        .help("Scan again, or choose something else to map")
        .accessibilityLabel("Scan options")
    }
}

/// The selection in one glass capsule (or, with nothing selected, how the map was made), fused with Review…, like
/// the review screens' bar.
private struct LensSelectionBar: View {
    let model: SpaceLensModel
    let tree: SpaceTree
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let count = model.selectedNodes.count
        GlassGroup(spacing: Metrics.gap) {
            HStack(spacing: Metrics.inset) {
                HStack(spacing: Metrics.inner) {
                    Image(systemName: count == 0 ? "circle.dashed" : "checkmark.circle.fill")
                        .font(TypeScale.lead)
                        .foregroundStyle(count == 0 ? Palette.tertiary : Palette.amber)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .accessibilityHidden(true)
                    Text(count == 0 ? "Mac Storage · \(Format.bytes(tree.root.size))"
                                    : "\(Format.items(count)) selected · \(Format.bytes(model.selectedSize))")
                        .font(TypeScale.body.weight(count == 0 ? .regular : .semibold))
                        .foregroundStyle(count == 0 ? Palette.secondary : Palette.cream)
                        .monospacedDigit()
                        .lineLimit(1)
                        .rollingNumber(Double(model.selectedSize))
                        .layoutPriority(1)
                        .accessibilityLabel("Selection")
                        .accessibilityValue(count == 0 ? "Nothing selected" : "\(Format.items(count)), \(Format.bytes(model.selectedSize))")
                    if count > 0 {
                        Button("Clear") { Motion.perform(reduceMotion, Motion.snappy) { model.selection.removeAll() } }
                            .buttonStyle(LensQuietButtonStyle())
                            .accessibilityLabel("Clear selection")
                            .transition(.blurFade)
                    }
                    Spacer(minLength: 8)
                    Group {
                        if count == 0 {
                            Text(mappedText)
                        } else {
                            Label("Goes to the \(TrashWording.name), with Undo", systemImage: "arrow.uturn.backward")
                        }
                    }
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
                }
                .padding(.leading, Metrics.section)
                .padding(.trailing, Metrics.gap)
                .frame(height: 40)
                .glassCapsule()
                Button("Review…") { model.review() }
                    .buttonStyle(PrimaryButtonStyle())
                    .frame(height: 40)
                    .disabled(count == 0)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityHint(count == 0 ? "Select folders or files first" : "Lists them and asks before moving anything")
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: model.selectedSize)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection actions")
    }

    /// "497 files · 468 folders · mapped in under 0.1 s".
    private var mappedText: String {
        let stats = tree.stats
        return "\(stats.files.formatted()) \(stats.files == 1 ? "file" : "files") · "
            + "\(stats.directories.formatted()) \(stats.directories == 1 ? "folder" : "folders") · mapped in "
            + (stats.duration < 0.1 ? "under 0.1 s" : "\(stats.duration.formatted(.number.precision(.fractionLength(1)))) s")
            + (stats.duration >= 0.5 ? " · \(Int(stats.filesPerSecond).formatted()) files/s" : "")
    }
}

/// A small text button inside a glass bar or panel: a quiet capsule fill in its tint, brighter on hover (never glass
/// on glass). Space Lens's Clear and History's Put Back and Open Trash.
struct LensQuietButtonStyle: ButtonStyle {
    var tint: Color = Palette.cream

    func makeBody(configuration: Configuration) -> some View {
        QuietLabel(configuration: configuration, tint: tint)
    }

    private struct QuietLabel: View {
        let configuration: ButtonStyleConfiguration
        let tint: Color
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let neutral = tint == Palette.cream
            configuration.label
                .font(TypeScale.label)
                .foregroundStyle(neutral ? Palette.cream.opacity(hovering ? 1 : 0.85) : tint)
                .padding(.horizontal, Metrics.control)
                .padding(.vertical, Metrics.tight)
                .background(Capsule().fill(tint.opacity(configuration.isPressed ? 0.24 : hovering ? 0.18 : neutral ? 0.08 : 0.12)))
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.5)
                .onHover { hovering = $0 }
        }
    }
}

/// Interactive 3D sculpted glass archipelago using the existing proportional binary layout.
private struct StorageAtlasLandscapeView: View {
    @Bindable var model: SpaceLensModel
    let tree: SpaceTree
    var mode: LensMapMode = .allFiles
    var candidates: LensCandidateIndex = .empty

    /// HouseKeeper dark-glass terrain accent palette: teal, glacier cyan, warm amber sand, mint, and slate teal.
    private static let tints: [Color] = [
        Palette.pool,
        Palette.turquoise,
        Palette.amber,
        Palette.mint,
        Color(hex: 0x569DAA),
    ]

    /// A stable fallback tint per name, independent of ordering or launch, so tiles keep their
    /// colour when sizes change or neighbours appear.
    private static func stableIndex(for name: String) -> Int {
        var hash = 0
        for scalar in name.lowercased().unicodeScalars {
            hash = (hash &* 31 &+ Int(scalar.value)) & 0x7fff_ffff
        }
        return tints.isEmpty ? 0 : hash % tints.count
    }

    private static func tint(for name: String) -> Color {
        switch name.lowercased() {
        case "applications": Palette.turquoise
        case "photos & videos", "photos", "pictures", "movies", "documents": Palette.amber
        case "system", "downloads", "desktop": Palette.mint
        case "users": Palette.pool
        case "other": Color(hex: 0x569DAA)
        default: tints[stableIndex(for: name)]
        }
    }

    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(AppModel.self) private var app
    @FocusState private var mapFocused: Bool

    @State private var navigationAnchor: UnitPoint = .center

    private struct Tile: Identifiable {
        let node: SpaceNode
        let rect: CGRect
        let tint: Color
        let share: Double
        var id: Int32 { node.id }
    }

    var body: some View {
        let isOpaque = opaque || GlassSupport.forceOpaque
        let isHighContrast = contrast == .increased || GlassSupport.forceHighContrast
        let allChildren = tree.children(of: model.current).filter { $0.size > 0 }
        let filtered = mode == .cleanupCandidates
            ? allChildren.filter { candidates.contains(under: tree.url(of: $0.id).path) }
            : allChildren
        // Name order keeps geometry stable when a size moves a little; the list still sorts by choice.
        let children = filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let totalBytes = max(Int64(1), children.reduce(Int64(0)) { $0 + $1.size })

        GeometryReader { geo in
            ZStack {
            if !isOpaque {
                AtlasContourBackdrop()
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            if children.isEmpty {
                if mode == .cleanupCandidates {
                    ModuleEmptyState(
                        symbol: "line.3.horizontal.decrease.circle",
                        tint: LensColors.accent,
                        title: candidates.isEmpty ? "No cleanup candidates yet" : "No cleanup candidates here",
                        message: candidates.isEmpty
                            ? "Run a scan in Reclaim (Smart Care) first. The map then marks items from that scan when you choose Cleanup candidates."
                            : "None of the items in this folder were marked by your last Reclaim scan. Switch to All files to see everything."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ModuleEmptyState(
                        symbol: "square.grid.2x2",
                        tint: LensColors.accent,
                        title: "Empty folder",
                        message: "No sized items to display in this folder."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                let inset: CGFloat = 10
                let fullRect = CGRect(origin: .zero, size: geo.size).insetBy(dx: inset, dy: inset)
                let initial = Self.layout(nodes: children, totalBytes: totalBytes, in: fullRect)
                    .filter { $0.rect.width >= 48 && $0.rect.height >= 44 }
                let hasHiddenSmaller = initial.count < children.count
                let mapRect = hasHiddenSmaller
                    ? CGRect(x: fullRect.minX, y: fullRect.minY, width: fullRect.width, height: max(80, fullRect.height - 24))
                    : fullRect
                let tiles = hasHiddenSmaller
                    ? Self.layout(nodes: children, totalBytes: totalBytes, in: mapRect)
                        .filter { $0.rect.width >= 48 && $0.rect.height >= 44 }
                    : initial
                VStack(alignment: .leading, spacing: 4) {
                    ZStack(alignment: .topLeading) {
                        ForEach(tiles) { tile in
                            tileView(tile, canvasSize: geo.size, isOpaque: isOpaque, isHighContrast: isHighContrast)
                                .frame(width: max(0, tile.rect.width - 8), height: max(0, tile.rect.height - 8))
                                .offset(x: tile.rect.minX + 4, y: tile.rect.minY + 4)
                        }
                    }
                    .frame(width: geo.size.width, height: hasHiddenSmaller ? max(80, geo.size.height - 24) : geo.size.height, alignment: .topLeading)
                    if hasHiddenSmaller {
                        let hidden = children.filter { child in !tiles.contains(where: { $0.node.id == child.id }) }
                        let hiddenBytes = hidden.reduce(Int64(0)) { $0 + max(0, $1.size) }
                        Text("\(Format.items(hidden.count)) too small for the map (\(Format.bytes(hiddenBytes))) are in the list")
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.secondary)
                            .padding(.horizontal, 12)
                            .allowsHitTesting(false)
                    }
                }
                .focusable()
                .focused($mapFocused)
                .focusEffectDisabled()
                .overlay(alignment: .topTrailing) {
                    if mapFocused && app.keyboardNavigated {
                        Text("Map focused · Return opens selected folder")
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.cream)
                            .padding(Metrics.inset)
                            .background(Palette.backgroundInk, in: Capsule())
                            .padding(Metrics.inner)
                            .allowsHitTesting(false)
                    }
                }
                .onKeyPress(.return) {
                    guard let selectedID = model.selection.ids.first,
                          model.selection.ids.count == 1,
                          tree[selectedID].isDirectory else { return .ignored }
                    openFolder(selectedID, anchor: .center)
                    return .handled
                }
            }
            }
            .id(model.current)
            .transition(reduceMotion ? .identity : .asymmetric(
                insertion: .scale(scale: 0.83, anchor: navigationAnchor).combined(with: .opacity),
                removal: .scale(scale: 1.12, anchor: navigationAnchor).combined(with: .opacity)))
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.30), value: model.current)
        .clipped()
        .padding(Metrics.tight)
        .reviewPanel()
    }

    private func openFolder(_ id: Int32, anchor: UnitPoint) {
        navigationAnchor = anchor
        Motion.perform(reduceMotion, Motion.snappy) { model.open(id) }
    }

    private func territoryLabel(_ tile: Tile, isHero: Bool, showSize: Bool) -> some View {
        let node = tile.node
        let glyph = node.isDirectory ? "folder.fill" : LensColors.symbol(for: node)
        let pct = max(1, Int((tile.share * 100).rounded()))

        return Group {
            if isHero {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(tile.tint.opacity(0.22))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(tile.tint.opacity(0.45), lineWidth: 0.8)
                                )
                            Image(systemName: glyph)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(tile.tint)
                        }
                        .frame(width: 28, height: 28)

                        Spacer(minLength: 6)

                        Text("\(pct)%")
                            .font(TypeScale.badge)
                            .monospacedDigit()
                            .foregroundStyle(Palette.cream.opacity(0.92))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(tile.tint.opacity(0.22)))
                            .overlay(Capsule().strokeBorder(tile.tint.opacity(0.38), lineWidth: 0.7))
                    }

                    Spacer(minLength: 6)

                    Text(node.displayName)
                        .font(TypeScale.headline)
                        .foregroundStyle(Palette.cream)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(Format.bytes(node.size))
                        .font(TypeScale.bodyStrong)
                        .foregroundStyle(Palette.cream.opacity(0.88))
                        .monospacedDigit()
                        .lineLimit(1)

                    GeometryReader { barGeo in
                        Capsule()
                            .fill(Palette.cream.opacity(0.10))
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(LinearGradient(
                                        colors: [tile.tint, tile.tint.opacity(0.65)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ))
                                    .frame(width: max(8, barGeo.size.width * min(1, max(0.05, tile.share))))
                            }
                    }
                    .frame(height: 3.5)
                }
                .padding(14)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Image(systemName: glyph)
                        .font(.system(size: showSize ? 13 : 11, weight: .semibold))
                        .foregroundStyle(tile.tint)
                        .accessibilityHidden(true)
                    Spacer(minLength: 2)
                    Text(node.displayName)
                        .font(TypeScale.captionStrong)
                        .foregroundStyle(Palette.cream)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if showSize {
                        Text(Format.bytes(node.size))
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(showSize ? 10 : 7)
            }
        }
        .allowsHitTesting(false)
    }

    private func tileView(_ tile: Tile, canvasSize: CGSize, isOpaque: Bool, isHighContrast: Bool) -> some View {
        let node = tile.node
        let isSelected = model.selection.contains(node.id)
        let isHovered = model.hovered == node.id
        let isHero = tile.rect.width >= 156 && tile.rect.height >= 110
        let showLabel = tile.rect.width >= 64 && tile.rect.height >= 48
        let showSize = tile.rect.width >= 86 && tile.rect.height >= 64

        let corner = min(18, max(8, min(tile.rect.width, tile.rect.height) * 0.14))
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let depth: CGFloat = isOpaque ? 0 : min(7, 2.5 + tile.share * 6.5)

        return ZStack {
            if !isOpaque {
                // Physical glass plateau thickness skirt
                shape.fill(Palette.backgroundDeep.opacity(0.85))
                    .offset(y: depth)
                shape.strokeBorder(tile.tint.opacity(0.28), lineWidth: 0.9)
                    .offset(y: depth * 0.65)
            }

            // Smoked-teal optical glass face
            if isOpaque {
                shape.fill(Palette.backgroundBottom)
                    .overlay(shape.fill(tile.tint.opacity(isSelected ? 0.30 : 0.16)))
            } else {
                shape.fill(LinearGradient(
                    stops: [
                        .init(color: tile.tint.opacity(isSelected ? 0.36 : (isHovered ? 0.30 : 0.24)), location: 0),
                        .init(color: Palette.backgroundBottom.opacity(0.76), location: 0.65),
                        .init(color: Palette.backgroundDeep.opacity(0.88), location: 1.0)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))

                // Soft upper-left optical light catch
                shape.fill(LinearGradient(
                    colors: [.white.opacity(isHovered || isSelected ? 0.14 : 0.08), .clear],
                    startPoint: .topLeading,
                    endPoint: .center
                ))

                if isHero {
                    AtlasTerritoryContour(cornerRadius: corner, tint: tile.tint)
                }
            }

            // Precision glass bevel rim
            shape.strokeBorder(
                isHighContrast
                    ? AnyShapeStyle(Palette.cream.opacity(isSelected ? 0.95 : 0.65))
                    : AnyShapeStyle(LinearGradient(
                        colors: [
                            isSelected ? Palette.cream.opacity(0.92) : .white.opacity(isHovered ? 0.65 : 0.34),
                            tile.tint.opacity(isSelected ? 0.72 : 0.36),
                            .white.opacity(0.08)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )),
                lineWidth: isHighContrast ? (isSelected ? 2.2 : 1.5) : (isSelected ? 1.9 : (isHovered ? 1.4 : 0.9))
            )

            if showLabel {
                territoryLabel(tile, isHero: isHero, showSize: showSize)
            } else {
                Image(systemName: node.isDirectory ? "folder.fill" : LensColors.symbol(for: node))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tile.tint)
            }
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(TypeScale.lead)
                    .foregroundStyle(Palette.backgroundInk, Palette.cream)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(Metrics.compact)
                    .accessibilityHidden(true)
            }
        }
        .padding(.bottom, depth)
        .scaleEffect(reduceMotion ? 1 : (isHovered ? 1.018 : (isSelected ? 0.99 : 1)))
        .shadow(
            color: (isSelected || isHovered) && !isOpaque ? tile.tint.opacity(0.32) : .black.opacity(0.24),
            radius: isHovered ? 14 : 8,
            y: isHovered ? 6 : 4
        )
        .zIndex(isHovered ? 1 : 0)
        .animation(reduceMotion ? nil : Motion.snappy, value: isHovered)
        .animation(reduceMotion ? nil : Motion.snappy, value: isSelected)
        .contentShape(shape)
        .help("\(node.displayName) · \(Format.bytes(node.size))")
        .onHover { hovering in
            if hovering {
                model.hovered = node.id
            } else if model.hovered == node.id {
                model.hovered = nil
            }
        }
        .onTapGesture(count: 2) {
            if node.isDirectory {
                openFolder(node.id, anchor: UnitPoint(x: tile.rect.midX / max(1, canvasSize.width), y: tile.rect.midY / max(1, canvasSize.height)))
            } else {
                Motion.perform(reduceMotion, Motion.snappy) { model.toggle(node.id) }
            }
        }
        .onTapGesture(count: 1) {
            Motion.perform(reduceMotion, Motion.snappy) { model.toggle(node.id) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.displayName)
        .accessibilityValue(Format.bytes(node.size))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            if model.protection(of: node.id) == nil { model.toggle(node.id) }
        }
        .accessibilityAction(named: "Open folder") {
            if node.isDirectory && node.status == .complete { openFolder(node.id, anchor: .center) }
        }
    }

    private static func layout(nodes: [SpaceNode], totalBytes: Int64, in rect: CGRect) -> [Tile] {
        var result: [Tile] = []
        split(nodes: nodes[...], totalBytes: totalBytes, in: rect, into: &result)
        return result
    }

    private static func split(nodes: ArraySlice<SpaceNode>, totalBytes: Int64, in rect: CGRect, into result: inout [Tile]) {
        guard !nodes.isEmpty, rect.width > 1, rect.height > 1 else { return }
        if nodes.count == 1, let only = nodes.first {
            let share = Double(only.size) / Double(max(Int64(1), totalBytes))
            result.append(Tile(node: only, rect: rect, tint: tint(for: only.displayName), share: share))
            return
        }

        let total = nodes.reduce(Int64(0)) { $0 + $1.size }
        guard total > 0 else { return }

        var running: Int64 = 0
        var splitIndex = nodes.startIndex
        let half = total / 2
        for idx in nodes.indices {
            running += nodes[idx].size
            splitIndex = nodes.index(after: idx)
            if running >= half || splitIndex == nodes.endIndex {
                break
            }
        }
        if splitIndex == nodes.endIndex {
            splitIndex = nodes.index(before: nodes.endIndex)
        }

        let firstSlice = nodes[nodes.startIndex..<splitIndex]
        let secondSlice = nodes[splitIndex..<nodes.endIndex]
        let firstSum = firstSlice.reduce(Int64(0)) { $0 + $1.size }
        let ratio = CGFloat(firstSum) / CGFloat(total)

        let (r1, r2): (CGRect, CGRect)
        if rect.width >= rect.height {
            let w1 = rect.width * ratio
            r1 = CGRect(x: rect.minX, y: rect.minY, width: w1, height: rect.height)
            r2 = CGRect(x: rect.minX + w1, y: rect.minY, width: rect.width - w1, height: rect.height)
        } else {
            let h1 = rect.height * ratio
            r1 = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h1)
            r2 = CGRect(x: rect.minX, y: rect.minY + h1, width: rect.width, height: rect.height - h1)
        }

        split(nodes: firstSlice, totalBytes: totalBytes, in: r1, into: &result)
        split(nodes: secondSlice, totalBytes: totalBytes, in: r2, into: &result)
    }
}

/// Delicate topographic arcs clipped inside large Storage Atlas glass plateaus.
private struct AtlasTerritoryContour: View {
    let cornerRadius: CGFloat
    let tint: Color

    var body: some View {
        Canvas { context, size in
            let origin = CGPoint(x: size.width * 0.88, y: size.height * 0.22)
            for ring in 1...4 {
                let r = CGFloat(ring) * min(size.width, size.height) * 0.26
                let rect = CGRect(x: origin.x - r, y: origin.y - r, width: r * 2, height: r * 2)
                context.stroke(Path(ellipseIn: rect), with: .color(tint.opacity(0.14)), lineWidth: 0.75)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .allowsHitTesting(false)
    }
}

/// Decorative contours stay behind the measured islands and never intercept input.
private struct AtlasContourBackdrop: View {
    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width * 0.52, y: size.height * 0.48)
            for index in 1...12 {
                let radius = CGFloat(index) * max(size.width, size.height) / 18
                var path = Path()
                for step in 0...96 {
                    let angle = Double(step) * 2 * .pi / 96
                    let wave = 1 + 0.09 * sin(angle * 3 + Double(index) * 0.16)
                    let point = CGPoint(x: centre.x + radius * CGFloat(cos(angle) * wave),
                                        y: centre.y + radius * CGFloat(sin(angle) * wave) * 0.72)
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                context.stroke(path, with: .color(Palette.cream.opacity(0.07)), lineWidth: 0.7)
            }
        }
        .clipped()
    }
}
