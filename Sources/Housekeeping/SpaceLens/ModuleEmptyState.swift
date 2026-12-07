import SwiftUI

/// Empty and permission states for the module screens (SPEC §3.6): what's empty, a count
/// ("0 items"), a hint, and at most one action. Shared by the module views (M7); it grew out of
/// Space Lens's quiet panel state, which is why it lives here.
///
/// Design v2: the symbol sits on an `IconTile` (a quiet one inside a glass panel, never glass on glass; a
/// prominent one on the window backdrop) and the count is a `Badge`. It never moves. VoiceOver reads the title
/// as a heading, then the count and hint as one line, then the action.
struct ModuleEmptyState: View {
    enum Surface { case panel, backdrop }

    let symbol: String
    let tint: Color
    let title: String
    /// "0 items", "0 apps"…: says plainly that the list is empty rather than unfinished.
    var count: String?
    var message = ""
    var surface: Surface = .panel
    var actionTitle: String?
    /// Amber primary button (e.g. the Full Disk Access deep link) instead of clear glass.
    var prominent = false
    var actionHint: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: Metrics.inner) {
            Spacer(minLength: 0)
            IconTile(symbol: symbol, accent: tint, size: surface == .panel ? 52 : 72, prominent: surface == .backdrop)
                .padding(.bottom, Metrics.tight)
            Text(title)
                .font(surface == .panel ? TypeScale.headline : TypeScale.title)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if count != nil || !message.isEmpty {
                VStack(spacing: Metrics.compact) {
                    if let count { Badge(text: count) }
                    if !message.isEmpty {
                        Text(message)
                            .font(TypeScale.body)
                            .foregroundStyle(Palette.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 440)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if let actionTitle, let action {
                button(actionTitle, action: action)
                    .padding(.top, Metrics.tight)
                    .accessibilityHint(actionHint ?? "")
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(surface == .panel ? Metrics.page : Metrics.stateInset)
    }

    @ViewBuilder private func button(_ title: String, action: @escaping () -> Void) -> some View {
        if prominent {
            Button(title, action: action).buttonStyle(PrimaryButtonStyle())
        } else {
            Button(title, action: action).buttonStyle(SecondaryButtonStyle())
        }
    }
}

/// "Needs Full Disk Access" with the deep link to System Settings › Privacy & Security ›
/// Full Disk Access (`AppModel.openFullDiskAccessSettings`). Opening the pane is the only action.
struct FullDiskAccessState: View {
    @Environment(AppModel.self) private var app
    var message = "macOS keeps this place private. Allow HouseKeeper under Full Disk Access in System Settings, then scan again."
    var surface: ModuleEmptyState.Surface = .panel

    var body: some View {
        ModuleEmptyState(symbol: "lock.shield", tint: Palette.warning, title: "Needs Full Disk Access",
                         message: message, surface: surface, actionTitle: "Open System Settings", prominent: true,
                         actionHint: "Opens Privacy & Security, Full Disk Access, in System Settings") {
            app.openFullDiskAccessSettings()
        }
    }
}
