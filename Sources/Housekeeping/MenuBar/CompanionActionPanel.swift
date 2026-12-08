import AppKit
import HousekeepingCore
import SwiftUI

// The Quick Actions panel (M17, M23): what the open tile does, its progress and its measured result, with the
// idle-app and "Free up now" lists. Split from CompanionActionsCard.swift (M25).

/// What the open tile does, then its progress, then its measured result.
struct ActionPanel: View {
    let actions: CompanionQuickActions
    let live: CompanionLiveModel
    let action: CompanionQuickActions.Action

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.control) {
            switch actions.phase {
            case .reviewing:
                review
            case .running:
                // M25 review: the action's own symbol pulses; the label wraps, so it gets no sweep.
                HStack(spacing: Metrics.control) {
                    CompanionWorkingSymbol(symbol: action.symbol, tint: action.tint)
                    Text(runningText).font(TypeScale.label).foregroundStyle(CompanionInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            case .finished(let result):
                ResultView(result: result, tint: action.tint) { actions.done() }
            }
        }
        .padding(Metrics.inner)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(action.tint.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).strokeBorder(action.tint.opacity(0.32), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .shake(on: failed) // M25: one nudge when an action fails, then stillness
    }

    private var failed: Bool {
        if case .finished(let result) = actions.phase { return !result.succeeded }
        return false
    }

    @ViewBuilder private var review: some View {
        VStack(alignment: .leading, spacing: Metrics.tight) {
            Text(question).font(TypeScale.bodyStrong).foregroundStyle(CompanionInk.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(explanation).font(TypeScale.caption).foregroundStyle(CompanionInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if action == .quitIdle {
            IdleAppsList(actions: actions, live: live)
        } else if action == .freeUp {
            FreeUpPartsList(actions: actions)
            if actions.freeUpPlan.selected.contains(.memory) { RouteNote(asksForPassword: actions.asksForPassword(action)) }
        } else {
            RouteNote(asksForPassword: actions.asksForPassword(action))
        }
        HStack(spacing: Metrics.compact) {
            Spacer(minLength: 0)
            Button("Cancel") { actions.close() }
                .buttonStyle(CompanionPillButtonStyle())
                .keyboardShortcut(.cancelAction) // Escape cancels here, not the whole window (M22 KB-8)
            if action != .quitIdle || !actions.idleApps.isEmpty {
                Button {
                    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                    actions.confirm()
                } label: {
                    Label(confirmTitle, systemImage: action.symbol)
                }
                .buttonStyle(CompanionPillButtonStyle(tint: Palette.amber, prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled((action == .quitIdle && actions.selectedIdleApps.isEmpty)
                          || (action == .freeUp && actions.freeUpPlan.selectedParts.isEmpty))
            }
        }
    }

    private var question: String {
        switch action {
        case .freeMemory: "Free up RAM?"
        case .quitIdle: actions.idleApps.isEmpty && actions.idleLoaded ? "No idle apps" : "Quit apps you aren't using?"
        case .flushDNS: "Flush the DNS cache?"
        case .freeUp: "Free up now?"
        }
    }

    private var explanation: String {
        switch action {
        case .freeMemory:
            let cached = live.memory.map { "the \(Format.memory($0.cached)) of" } ?? "the"
            return "Drops \(cached) files macOS keeps cached in memory. Apps keep their own memory, and macOS refills the cache as you work, so the gain is temporary. To free memory for good, quit apps you aren't using."
        case .quitIdle:
            let minutes = Int(IdleApps.threshold / 60)
            guard actions.idleLoaded else { return "Looking for apps you haven't used in \(minutes) minutes…" }
            if !actions.idleApps.isEmpty {
                return "You haven't switched to these in \(minutes) minutes or more, and they still hold memory. Each is asked to quit, like choosing Quit in its menu, and can ask to save first. HouseKeeper never force-quits."
            }
            return actions.watchedLongEnough
                ? "You've used every open app in the last \(minutes) minutes."
                : "HouseKeeper notes which apps you switch to while it runs (kept in memory only). Apps you leave alone for \(minutes) minutes will show up here."
        case .flushDNS:
            return "Your Mac forgets the website addresses it remembered and looks them up fresh. Helps when a site won't load after a network or VPN change. Nothing else changes."
        case .freeUp:
            return "Runs the ticked parts in order: safe junk goes to the \(TrashWording.name) (with Undo in the Disk card), macOS drops its file cache, and idle apps are asked to quit. Untick what you'd rather keep."
        }
    }

    private var confirmTitle: String {
        switch action {
        case .freeMemory: "Free Up RAM"
        case .quitIdle: "Quit \(CompanionQuickActions.apps(actions.selectedIdleApps.count))"
        case .flushDNS: "Flush DNS"
        case .freeUp: "Free up"
        }
    }

    private var runningText: String {
        switch action {
        case .freeMemory: "Freeing memory. This can take a few seconds…"
        case .quitIdle: "Asking \(CompanionQuickActions.apps(actions.selectedIdleApps.count)) to quit…"
        case .flushDNS: "Flushing the DNS cache…"
        case .freeUp:
            switch actions.freeUpStep {
            case .junk: "Moving safe junk to the \(TrashWording.name)…"
            case .memory: "Freeing memory. This can take a few seconds…"
            case .idleApps: "Asking \(CompanionQuickActions.apps(actions.selectedIdleApps.count)) to quit…"
            case nil: "Starting…"
            }
        }
    }
}

/// How an admin action runs: through the helper (no password) or behind macOS's password prompt.
private struct RouteNote: View {
    let asksForPassword: Bool

    var body: some View {
        Label {
            Text(asksForPassword ? "macOS asks for your administrator password."
                                 : "Runs through HouseKeeper's helper, so no password is needed.")
        } icon: {
            Image(systemName: asksForPassword ? "key.fill" : "checkmark.shield.fill")
                .foregroundStyle(asksForPassword ? Palette.amber : Palette.mint)
        }
        .font(TypeScale.footnote)
        .foregroundStyle(CompanionInk.muted)
    }
}

private struct IdleAppsList: View {
    let actions: CompanionQuickActions
    let live: CompanionLiveModel

    var body: some View {
        if !actions.idleLoaded {
            HStack(spacing: Metrics.compact) {
                CompanionWorkingSymbol(symbol: CompanionQuickActions.Action.quitIdle.symbol, size: 20)
                Text("Measuring apps…").font(TypeScale.caption).foregroundStyle(CompanionInk.muted)
            }
        } else if !actions.idleApps.isEmpty {
            VStack(spacing: 3) {
                ForEach(Array(actions.idleApps.enumerated()), id: \.element.id) { index, idle in
                    IdleAppRow(app: idle.app, unused: idle.unused, icon: live.icon(for: idle.app),
                               selected: actions.idleSelection.contains(idle.app.pid),
                               mayPlayAudio: IdleApps.mayPlayAudio(idle.app)) { actions.toggleSelection(idle.app) }
                        .staggeredAppear(index)
                }
            }
        }
    }
}

/// The "Free up now" list: a tick per part, like the idle-app rows.
private struct FreeUpPartsList: View {
    let actions: CompanionQuickActions
    @State private var hovering: FreeUpPlan.Part.Kind?
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(spacing: 3) {
            ForEach(Array(actions.freeUpPlan.parts.enumerated()), id: \.element.id) { index, part in
                let selected = actions.freeUpPlan.selected.contains(part.kind)
                Button { actions.toggleFreeUpPart(part.kind) } label: {
                    HStack(spacing: Metrics.compact) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(TypeScale.subtitle)
                            .foregroundStyle(selected ? Palette.amber : CompanionInk.muted)
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        Text(part.title).font(TypeScale.note.weight(.semibold)).foregroundStyle(CompanionInk.primary)
                            .lineLimit(1).layoutPriority(1)
                        Spacer(minLength: 4)
                        Text(part.detail).font(TypeScale.footnote).monospacedDigit().foregroundStyle(CompanionInk.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, Metrics.compact)
                    .padding(.vertical, Metrics.tight)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Palette.cream.opacity(hovering == part.kind ? 0.08 : 0.04)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(!part.isAvailable)
                .opacity(part.isAvailable ? 1 : 0.55)
                .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside ? part.kind : nil } }
                .accessibilityLabel("\(part.title), \(part.detail)")
                .accessibilityValue(part.isAvailable ? (selected ? "Ticked" : "Unticked") : "Nothing to do")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .staggeredAppear(index)
            }
        }
    }
}

private struct IdleAppRow: View {
    let app: MemoryApp
    let unused: TimeInterval
    let icon: NSImage?
    let selected: Bool
    let mayPlayAudio: Bool
    let toggle: () -> Void
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Metrics.compact) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(TypeScale.subtitle)
                    .foregroundStyle(selected ? Palette.amber : CompanionInk.muted)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                Group {
                    if let icon { Image(nsImage: icon).resizable().interpolation(.high) } else { Image(systemName: "app.dashed").resizable() }
                }
                .frame(width: 18, height: 18)
                Text(app.name).font(TypeScale.note.weight(.semibold)).foregroundStyle(CompanionInk.primary)
                    .lineLimit(1).truncationMode(.middle)
                    .layoutPriority(1)
                Group {
                    if mayPlayAudio {
                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(Palette.warning)
                            .help("May be playing or in a call, so it isn't ticked.")
                    } else {
                        Text(IdleApps.duration(unused)).foregroundStyle(CompanionInk.muted)
                            .help("Not brought to the front for \(IdleApps.duration(unused)).")
                    }
                }
                .font(TypeScale.fine)
                Spacer(minLength: 4)
                Text(app.footprint > 0 ? Format.memory(app.footprint) : "—")
                    .font(TypeScale.caption).monospacedDigit().foregroundStyle(CompanionInk.secondary)
            }
            .padding(.horizontal, Metrics.compact)
            .padding(.vertical, Metrics.tight)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.cream.opacity(hovering ? 0.08 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
        .accessibilityLabel("\(app.name), \(Format.memory(app.footprint)), unused for \(IdleApps.duration(unused))"
                            + (mayPlayAudio ? ", may be playing or in a call" : ""))
        .accessibilityValue(selected ? "Will quit" : "Stays open")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ResultView: View {
    let result: CompanionQuickActions.Result
    let tint: Color
    let done: () -> Void
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.control) {
            Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(TypeScale.title.weight(.regular))
                .foregroundStyle(result.succeeded ? Palette.mint : Palette.warning)
                .symbolEffect(.bounce, value: result)
                .symbolEffectsRemoved(reduceMotion)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(result.title).font(TypeScale.bodyStrong).foregroundStyle(CompanionInk.primary)
                if !result.detail.isEmpty {
                    Text(result.detail).font(TypeScale.caption).foregroundStyle(CompanionInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        HStack {
            Spacer(minLength: 0)
            Button("Done", action: done).buttonStyle(CompanionPillButtonStyle())
        }
    }
}
