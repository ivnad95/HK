import HousekeepingCore
import SwiftUI

/// The result screen: the path bar (back/forward and breadcrumb), the page header with the folder's size, the map
/// and the list panel side by side, and the selection bar.
struct SpaceMapScreen: View {
    @Bindable var model: SpaceLensModel
    @State private var confirmRestart: RestartKind?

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
                HStack(spacing: Metrics.inner) {
                    SphereMapView(model: model, tree: tree)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    LensListView(model: model, tree: tree)
                        .frame(width: 350)
                        .reviewPanel()
                }
                .padding(.horizontal, Metrics.inner)
                LensSelectionBar(model: model, tree: tree)
                    .padding(Metrics.inner)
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
            moreMenu
        }
    }

    /// "27 files", then whatever notes the chip didn't show.
    private func subtitle(_ node: SpaceNode, notes: ArraySlice<LensStatus>) -> String {
        let files = "\(Int(node.fileCount).formatted()) \(node.fileCount == 1 ? "file" : "files")"
        return ([files] + notes.map(\.text)).joined(separator: " · ")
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
                    Text(count == 0 ? "Select folders or files to review them for the Trash"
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
                            Label("Goes to the Trash, with Undo", systemImage: "arrow.uturn.backward")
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
