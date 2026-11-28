import SwiftUI

/// My Clutter's empty and permission states in the design v2 look: an `IconTile` instead of a circle disc, the
/// count as a `Badge` ("0 items": the list is empty, not unfinished), a short hint and at most one action.
/// A small private stand-in for `ModuleEmptyState`, which lives in another module's folder.
struct ClutterEmptyState: View {
    struct Action {
        let title: String
        let hint: String
        let run: () -> Void
    }

    let symbol: String
    let tint: Color
    let title: String
    var count: String?
    var message = ""
    /// Standing on the window backdrop (results) rather than inside a glass column.
    var large = false
    var action: Action?

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            IconTile(symbol: symbol, accent: tint, size: large ? 64 : 48, prominent: large)
            Text(title)
                .font(large ? TypeScale.title : TypeScale.columnTitle)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, large ? Metrics.header : Metrics.gap)
            if count != nil || !message.isEmpty {
                VStack(spacing: Metrics.compact) {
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
                .accessibilityElement(children: .combine)
                .padding(.top, Metrics.compact)
            }
            if let action {
                Button(action.title, action: action.run)
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityHint(action.hint)
                    .padding(.top, Metrics.section)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(large ? Metrics.stateInset : Metrics.block)
    }
}

/// "Needs Full Disk Access" with the deep link to System Settings (the only action).
struct ClutterAccessState: View {
    @Environment(AppModel.self) private var app
    let message: String

    var body: some View {
        ClutterEmptyState(symbol: "lock.shield", tint: Palette.warning, title: "Needs Full Disk Access", message: message,
                          action: .init(title: "Open System Settings",
                                        hint: "Opens Privacy & Security, Full Disk Access, in System Settings") {
                              app.openFullDiskAccessSettings()
                          })
    }
}
