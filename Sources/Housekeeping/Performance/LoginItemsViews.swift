import HousekeepingCore
import SwiftUI

/// Login items: read only on a click (macOS asks for a password), skeleton rows while macOS answers, then the list
/// grouped by kind. Changing them happens in System Settings (the heading's button).
struct LoginItemsCard: View {
    @Bindable var model: PerformanceModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        M5SectionCard(id: PerformanceModel.Section.loginItems.rawValue, title: "Login Items", detail: detail,
                      note: "Apps and helpers that open or run when you log in.") {
            Button("Login Items Settings") { model.openLoginItemsSettings() }
                .buttonStyle(SecondaryButtonStyle())
                .help("Turn login items on or off in System Settings")
        } content: {
            content.animation(reduceMotion ? nil : Motion.screen, value: model.loadingLoginItems)
            // One quiet line; the full explanation (how it's read, why it can't be switched here) is behind ⓘ.
            HStack(spacing: 4) {
                Text("Housekeeper only reads this list. Switch items on or off in System Settings.")
                    .lineLimit(1)
                InfoPopoverButton(text: LoginItemsReader.limits)
            }
            .font(TypeScale.caption)
            .foregroundStyle(Palette.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.top, 6)
        }
    }

    private var detail: String {
        switch model.loginItems {
        case .none: "Not loaded yet"
        case .loaded(let items): Format.items(items.count)
        case .unavailable: "Couldn't be read"
        }
    }

    @ViewBuilder private var content: some View {
        let accent = ModuleStyle.of(.performance).accent
        if model.loadingLoginItems {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    WorkingSpinner(tint: accent)
                    Text("Waiting for macOS… enter your password in the system dialog.")
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                ForEach(0..<5, id: \.self) { SkeletonRow(iconSize: 28, seed: $0) }
            }
            .transition(.blurFade)
        } else {
            switch model.loginItems {
            case .none:
                M5EmptyState(symbol: "person.crop.circle.badge.clock", tint: accent, title: "Not loaded yet",
                             message: "Reading the list changes nothing, but macOS asks for your administrator password once.",
                             actionTitle: "Show Login Items…",
                             actionHint: "macOS asks for your administrator password") { model.loadLoginItems() }
            case .unavailable(let message):
                M5EmptyState(symbol: "exclamationmark.triangle", tint: Palette.warning, title: "Couldn't read login items",
                             message: message, actionTitle: "Try Again") { model.loadLoginItems() }
            case .loaded(let items) where items.isEmpty:
                M5EmptyState(symbol: "checkmark.seal", tint: Palette.mint, title: "No login items", count: "0 items",
                             message: "No third-party app opens or runs at login.")
            case .loaded(let items):
                list(items)
            }
        }
    }

    private func list(_ items: [LoginItem]) -> some View {
        let groups: [(title: String, items: [LoginItem])] = [
            ("Open at login", items.filter { $0.kind == .loginItem }),
            ("Run in the background", items.filter { $0.kind != .loginItem }),
        ].filter { !$0.items.isEmpty }
        return VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                    HStack(spacing: 6) {
                        SectionCaption(group.title)
                        Badge(text: "\(group.items.count)")
                    }
                    .padding(.leading, 10)
                    .padding(.top, index == 0 ? 6 : 14)
                    .padding(.bottom, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    ForEach(group.items) { LoginItemRow(item: $0) }
                }
        }
    }
}

private struct LoginItemRow: View {
    let item: LoginItem

    private var developerLine: String {
        let parts = [item.developer, item.teamID.map { "Team \($0)" }].compactMap { $0 }
        return parts.isEmpty ? "Unknown developer" : parts.joined(separator: " · ")
    }

    var body: some View {
        ListRow(title: item.name, subtitle: developerLine,
                icon: .app(bundleID: item.bundleID, fallback: item.kind == .loginItem ? "person.crop.circle.badge.clock" : "gearshape.2"),
                iconSize: 28) {
            EmptyView()
        } trailing: {
            if item.isOn {
                Chip(text: "On", symbol: "checkmark.circle", tint: Palette.mint)
            } else {
                Chip(text: item.isAllowed ? "Off (by the app)" : "Off in System Settings", symbol: "pause.circle")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue([item.kind == .loginItem ? "Login item" : "App background item", developerLine,
                             item.isOn ? "On" : (item.isAllowed ? "Off (by the app)" : "Off in System Settings")]
            .joined(separator: ", "))
    }
}
