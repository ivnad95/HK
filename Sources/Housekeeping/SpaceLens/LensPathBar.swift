import HousekeepingCore
import SwiftUI

/// Back and forward in a glass capsule, then Root › … › current in another: the map's eyebrow row, above its
/// page header. ⌘[ and ⌘] go back and forward.
struct LensPathBar: View {
    let model: SpaceLensModel
    let tree: SpaceTree

    var body: some View {
        HStack(spacing: Metrics.control) {
            HStack(spacing: 0) {
                NavButton(symbol: "chevron.left", label: "Back", enabled: model.canGoBack) { model.goBack() }
                    .keyboardShortcut("[", modifiers: .command)
                Rectangle().fill(Palette.stroke).frame(width: 1, height: 14)
                NavButton(symbol: "chevron.right", label: "Forward", enabled: model.canGoForward) { model.goForward() }
                    .keyboardShortcut("]", modifiers: .command)
            }
            .padding(Metrics.pair)
            .glassCapsule()
            Breadcrumb(model: model, tree: tree)
            Spacer(minLength: 0)
        }
    }
}

/// An icon button inside the back/forward glass capsule.
private struct NavButton: View {
    let symbol: String
    let label: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(TypeScale.label.weight(.semibold))
                .frame(width: 30, height: 26)
                .pressable(in: Circle(), lift: false) // M26 D3: the wash and the hit area; nothing while disabled
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Palette.cream : Palette.tertiary)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// Root › … › current, in a glass capsule. Every segment jumps there; the current one carries a
/// highlight that glides as you move.
private struct Breadcrumb: View {
    let model: SpaceLensModel
    let tree: SpaceTree
    @Namespace private var current
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let chain = tree.ancestry(of: model.current)
        let shown: [Int32?] = chain.count > 5 ? [chain[0], nil] + chain.suffix(3) : chain.map { $0 }
        HStack(spacing: Metrics.pair) {
            ForEach(Array(shown.enumerated()), id: \.element) { index, id in
                HStack(spacing: Metrics.pair) {
                    if index > 0 {
                        Image(systemName: "chevron.compact.right")
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.tertiary)
                            .accessibilityHidden(true)
                    }
                    if let id { segment(id) } else {
                        Text("…").foregroundStyle(Palette.tertiary).padding(.horizontal, Metrics.tight).accessibilityLabel("More folders")
                    }
                }
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 10)), removal: .opacity))
            }
        }
        .padding(Metrics.pair)
        .glassCapsule()
        .animation(reduceMotion ? nil : Motion.snappy, value: model.current)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Path")
    }

    private func segment(_ id: Int32) -> some View {
        let isLast = id == model.current
        return Button { model.open(id) } label: {
            HStack(spacing: Metrics.inset) {
                if id == SpaceTree.rootID {
                    Image(systemName: rootSymbol).foregroundStyle(LensColors.accent).accessibilityHidden(true)
                }
                Text(id == SpaceTree.rootID ? (model.scannedTarget?.name ?? tree.root.name) : tree[id].name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(TypeScale.rowTitle.weight(isLast ? .semibold : .regular))
            .foregroundStyle(isLast ? Palette.cream : Palette.secondary)
            .padding(.horizontal, Metrics.control)
            .padding(.vertical, 5)
            .background {
                if isLast {
                    Capsule().fill(LensColors.accent.opacity(0.18))
                        .overlay(Capsule().strokeBorder(LensColors.accent.opacity(0.35), lineWidth: 0.5))
                        .matchedGeometryEffect(id: "crumb.current", in: current)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(CrumbButtonStyle())
        .disabled(isLast)
        .accessibilityLabel(isLast ? "Current folder \(tree[id].name)" : "Go to \(tree[id].name)")
    }

    private var rootSymbol: String {
        switch model.scannedTarget?.kind {
        case .startupDisk: "internaldrive"
        case .volume: "externaldrive"
        case .home: "house"
        default: "folder"
        }
    }
}

/// Quiet hover fill for breadcrumb segments (they sit inside the glass capsule).
private struct CrumbButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.pressable(pressed: configuration.isPressed, lift: false) // M26 D3
    }
}
