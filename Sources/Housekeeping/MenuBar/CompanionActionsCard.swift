import AppKit
import HousekeepingCore
import SwiftUI

/// "Quick Actions" (M17): three tiles (Free Up RAM, Quit Idle Apps, Flush DNS). A tile opens its panel with what
/// the action does, how it runs (helper or password) and Cancel / confirm. Nothing runs from the tile itself.
/// M23 adds "Free up now" above them: the three as one ticked list, confirmed once, run in order.
struct CompanionActionsCard: View {
    let actions: CompanionQuickActions
    let live: CompanionLiveModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        CompanionCard {
            CompanionCardHeader(symbol: "bolt.fill", tint: Palette.amber, title: "Quick Actions",
                                subtitle: "Each one asks before it runs") { EmptyView() }
            FreeUpRow(summary: actions.freeUpPlan.summary, isOpen: actions.open == .freeUp,
                      isRunning: actions.open == .freeUp && actions.isRunning,
                      isEnabled: !actions.freeUpPlan.availableParts.isEmpty && !(actions.isRunning && actions.open != .freeUp)) {
                Motion.perform(reduceMotion, Motion.spring) { actions.toggle(.freeUp) }
            }
            HStack(spacing: Metrics.compact) {
                ForEach(CompanionQuickActions.Action.tiles) { action in
                    ActionTile(action: action, subtitle: subtitle(action),
                               working: action == .quitIdle && !actions.idleLoaded, isOpen: actions.open == action,
                               isRunning: actions.open == action && actions.isRunning) {
                        Motion.perform(reduceMotion, Motion.spring) { actions.toggle(action) }
                    }
                    .disabled(actions.isRunning && actions.open != action)
                }
            }
            if let open = actions.open {
                ActionPanel(actions: actions, live: live, action: open)
                    .id(open)
                    .transition(.blurFade.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: actions.open)
        .animation(reduceMotion ? nil : Motion.spring, value: actions.phase)
    }

    private func subtitle(_ action: CompanionQuickActions.Action) -> String {
        switch action {
        case .freeMemory:
            return live.memory.map { "\(Format.memory($0.cached)) cached" } ?? "File cache"
        case .quitIdle:
            guard actions.idleLoaded else { return "Looking…" }
            guard !actions.idleApps.isEmpty else { return "None idle" }
            return "\(actions.idleApps.count) idle · \(Self.compact(actions.idleApps.reduce(0) { $0 + $1.app.footprint }))"
        case .flushDNS:
            return "Fresh lookups"
        case .freeUp:
            return actions.freeUpPlan.summary
        }
    }
}

extension CompanionActionsCard {
    /// "22 GB", "890 MB": whole numbers (binary units, like Format.memory), so a tile's subtitle fits.
    static func compact(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        if value >= 1_073_741_824 { return "\(Int((value / 1_073_741_824).rounded())) GB" }
        return "\(Int((value / 1_048_576).rounded())) MB"
    }
}

extension CompanionQuickActions.Action {
    var title: String {
        switch self {
        case .freeMemory: "Free Up RAM"
        case .quitIdle: "Quit Idle Apps"
        case .flushDNS: "Flush DNS"
        case .freeUp: "Free up now"
        }
    }

    var symbol: String {
        switch self {
        case .freeMemory: "memorychip"
        case .quitIdle: "moon.zzz"
        case .flushDNS: "network"
        case .freeUp: "sparkles"
        }
    }

    var tint: Color {
        switch self {
        case .freeMemory: CompanionTint.memory
        case .quitIdle: CompanionTint.compressed
        case .flushDNS: CompanionTint.download
        case .freeUp: Palette.amber
        }
    }
}

/// The full-width "Free up now" row: what the ticked parts give back, then the panel below on a click.
private struct FreeUpRow: View {
    let summary: String
    let isOpen: Bool
    let isRunning: Bool
    let isEnabled: Bool
    let onTap: () -> Void
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Metrics.control) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.amber.opacity(isOpen ? 0.35 : 0.22))
                    // M25 review: the row's own symbol pulses while it runs (no spinner in this window).
                    Image(systemName: "sparkles").font(TypeScale.subtitle.weight(.semibold)).foregroundStyle(Palette.amber)
                        .symbolEffect(.bounce, value: reduceMotion ? false : isOpen)
                        .symbolEffect(.pulse, isActive: isRunning && !reduceMotion)
                        .symbolEffectsRemoved(reduceMotion)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: Metrics.pair) {
                    Text("Free up now").font(TypeScale.rowTitle).foregroundStyle(CompanionInk.primary)
                    Text(summary).font(TypeScale.footnote).monospacedDigit().foregroundStyle(CompanionInk.muted)
                        .lineLimit(1).minimumScaleFactor(0.8).contentTransition(.opacity)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(TypeScale.glyph).foregroundStyle(CompanionInk.muted)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(Metrics.control)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous)
                .fill(Palette.amber.opacity(isOpen ? 0.18 : hovering ? 0.15 : 0.11)))
            .overlay(RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous)
                .strokeBorder(Palette.amber.opacity(isOpen ? 0.6 : 0.3), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.55)
        .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
        .accessibilityLabel("Free up now")
        .accessibilityValue(summary)
        .accessibilityHint("Shows the list. Nothing runs until you confirm.")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

private struct ActionTile: View {
    let action: CompanionQuickActions.Action
    let subtitle: String
    /// M25: the subtitle is a working label ("Looking…") while the tile's figure is still being read.
    var working = false
    let isOpen: Bool
    let isRunning: Bool
    let onTap: () -> Void
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(action.tint.opacity(isOpen ? 0.3 : 0.18))
                    // M25 review: the tile's own symbol pulses while its action runs (no spinner in this window).
                    Image(systemName: action.symbol)
                        .font(TypeScale.subtitle.weight(.semibold))
                        .foregroundStyle(action.tint)
                        .symbolEffect(.bounce, value: reduceMotion ? false : isOpen)
                        .symbolEffect(.pulse, isActive: isRunning && !reduceMotion)
                        .symbolEffectsRemoved(reduceMotion)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: Metrics.pair) {
                    Text(action.title).font(TypeScale.label.weight(.semibold)).foregroundStyle(CompanionInk.primary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(subtitle).font(TypeScale.footnote).monospacedDigit().foregroundStyle(CompanionInk.muted)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .contentTransition(.opacity)
                        .workingText(working)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Metrics.control)
            .background(RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous)
                .fill(Palette.cream.opacity(isOpen ? 0.11 : hovering ? 0.08 : 0.045)))
            .overlay(RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous)
                .strokeBorder(isOpen ? action.tint.opacity(0.6) : Palette.cream.opacity(0.07), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
        .accessibilityLabel(action.title)
        .accessibilityValue(subtitle)
        .accessibilityHint("Shows what it does. Nothing runs until you confirm.")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}
