import HousekeepingCore
import SwiftUI

/// Inline result on tinted glass, with Undo (and a quiet "Open Trash" link). Slides in from above the list.
struct PaneResultBanner: View {
    let symbol: String
    let tint: Color
    let text: String
    var undo: (() -> Void)?
    var openTrash: (() -> Void)?
    /// Undo is running (M25): the button shows a spinner and "Putting back…", the other buttons wait.
    var undoing = false
    /// Set when the banner shows a failure: the count so far, so the banner shakes once as it arrives and once more
    /// for every repeat (M25).
    var failure: Int?
    let dismiss: () -> Void
    @State private var shown = false
    @State private var shakes = 0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, accent: tint, size: 28)
                .symbolEffect(.bounce, value: shown)
            Text(text).font(TypeScale.body).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let openTrash {
                Button("Open \(TrashWording.name)", action: openTrash)
                    .buttonStyle(LinkButtonStyle())
                    .font(TypeScale.caption.weight(.medium))
            }
            if let undo {
                Button(action: undo) {
                    if undoing { WorkingLabel("Putting back…", tint: Palette.mint) } else { Text("Undo") }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(TypeScale.captionStrong).frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.tertiary)
            .accessibilityLabel("Dismiss")
        }
        .disabled(undoing)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        // A quiet fill: it sits inside a glass card or beside them, never glass on glass.
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(tint.opacity(0.14)))
        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
        .shake(on: shakes)
        .onAppear {
            if !reduceMotion { shown = true }
            if failure != nil { shakes += 1 }
        }
        .onChange(of: failure) { _, new in if new != nil { shakes += 1 } }
    }
}

/// An empty or permission state inside a section card: a squircle tile, the title, a count badge
/// ("0 items": the list is empty, not unfinished), one line of explanation and at most one action.
struct M5EmptyState: View {
    let symbol: String
    let tint: Color
    let title: String
    var count: String?
    var message = ""
    var actionTitle: String?
    var actionHint: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            IconTile(symbol: symbol, accent: tint, size: 64, prominent: true)
            Text(title)
                .font(TypeScale.title)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 18)
            if count != nil || !message.isEmpty {
                VStack(spacing: 8) {
                    if let count { Badge(text: count) }
                    if !message.isEmpty {
                        Text(message)
                            .font(TypeScale.body)
                            .foregroundStyle(Palette.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 420)
                    }
                }
                .padding(.top, 8)
                .accessibilityElement(children: .combine)
            }
            if let actionTitle, let action {
                // Clear glass: amber is for the page's one action in the header (M22 P2-6).
                Button(actionTitle, action: action)
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint(actionHint ?? "")
                    .padding(.top, 18)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Metrics.card)
    }
}

/// "Needs Full Disk Access" with the deep link to System Settings (the only action).
struct M5FullDiskAccessState: View {
    @Environment(AppModel.self) private var app
    let message: String

    var body: some View {
        M5EmptyState(symbol: "lock.shield", tint: Palette.warning, title: "Needs Full Disk Access", message: message,
                     actionTitle: "Open System Settings",
                     actionHint: "Opens Privacy & Security, Full Disk Access, in System Settings") {
            app.openFullDiskAccessSettings()
        }
    }
}

/// A group heading inside a card (a browser profile, an app, a kind of network): icon, name, quiet detail, a count
/// badge and one trailing element.
struct M5GroupHeader<Trailing: View>: View {
    let icon: RowIcon
    let title: String
    var detail: String?
    var count: String?
    var countTint: Color = Palette.cream
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            switch icon {
            case .tile(let symbol, let color): IconTile(symbol: symbol, accent: color, size: 22)
            case .app(let bundleID, let fallback): AppIconView(bundleID: bundleID, fallback: fallback, size: 22)
            }
            Text(title).font(TypeScale.rowTitle).lineLimit(1)
            if let detail {
                Text(detail).font(TypeScale.caption).foregroundStyle(Palette.tertiary).lineLimit(1).truncationMode(.middle)
            }
            if let count { Badge(text: count, tint: countTint) }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

extension M5GroupHeader where Trailing == EmptyView {
    init(icon: RowIcon, title: String, detail: String? = nil, count: String? = nil, countTint: Color = Palette.cream) {
        self.init(icon: icon, title: title, detail: detail, count: count, countTint: countTint) { EmptyView() }
    }
}
