import HousekeepingCore
import SwiftUI

/// One action as a list row: the module's tile with a small kind marker, title, module and time, item count,
/// size, and the Put Back column.
struct HistoryRow: View {
    let entry: HistoryEntry
    let state: PutBackState
    let working: Bool
    let putBack: () -> Void
    @Environment(\.reduceMotionEffective) private var reduceMotion
    /// Put-backs that came back only partly; each one shakes the status once (M25).
    @State private var partials = 0

    var body: some View {
        let style = ModuleStyle.of(entry.module)
        let restored = if case .putBack = state { true } else { false }
        ListRow(title: entry.displayAction, subtitle: "\(style.title) · \(entry.date.formatted(date: .omitted, time: .shortened))",
                minHeight: 50) {
            HistoryKindBadge(module: entry.module, kind: entry.kind)
                .symbolEffect(.bounce, value: reduceMotion ? false : restored) // once, as Put Back finishes (M25)
        } trailing: {
            // "1 item" says nothing about a single maintenance run or revoked permission.
            if entry.count > 0 && !(entry.kind == .other && entry.count == 1) {
                Text(entry.count == 1 ? "1 item" : "\(entry.count.formatted()) items")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .monospacedDigit()
            }
            Text(entry.bytes > 0 ? Format.bytes(entry.bytes) : "")
                .font(TypeScale.bodyEmphasis)
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(entry.kind == .putBack ? Palette.mint : Palette.cream)
                .frame(minWidth: 70, alignment: .trailing)
            // A ZStack keeps the column's width even when there's no status (EmptyView has no frame).
            ZStack(alignment: .trailing) { Color.clear.frame(width: 0, height: 0); status }
                .frame(width: 150, alignment: .trailing)
                .animation(reduceMotion ? nil : Motion.spring, value: state)
                .animation(reduceMotion ? nil : Motion.snappy, value: working)
                .shake(on: partials) // some of it couldn't come back
                .onChange(of: state) { _, new in if new == .putBack(partial: true) { partials += 1 } }
        }
        // One element per action: what happened, then module, time, count, size and Trash status.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.displayAction)
        .accessibilityValue(accessibilityValue)
        .accessibilityActions {
            if case .available = state, !working { Button("Put Back", action: putBack) }
        }
    }

    private var accessibilityValue: String {
        var parts = ["\(ModuleStyle.of(entry.module).title), \(entry.date.formatted(date: .omitted, time: .shortened))"]
        if entry.count > 0 && !(entry.kind == .other && entry.count == 1) { parts.append(Format.items(entry.count)) }
        if entry.bytes > 0 { parts.append(Format.bytes(entry.bytes)) }
        switch state {
        case .available(let items, _): parts.append(working ? "putting back" : "\(Format.items(items)) still in the \(TrashWording.name), can be put back")
        case .putBack(let partial): parts.append(partial ? "partly restored" : "restored")
        case .emptied: parts.append("emptied from \(TrashWording.name)")
        case .notApplicable: break
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var status: some View {
        switch state {
        case .available(let items, let bytes):
            if working {
                WorkingLabel("Putting back…", tint: Palette.mint)
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .transition(.blurFade)
            } else {
                Button(action: putBack) {
                    Label("Put Back", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(LensQuietButtonStyle(tint: Palette.mint))
                .help(items < entry.count
                      ? "\(Format.items(items)) of \(entry.count) (\(Format.bytes(bytes))) are still in the \(TrashWording.name)"
                      : "Put \(Format.items(items)) (\(Format.bytes(bytes))) back where they were")
                .accessibilityLabel("Put back \(entry.displayAction), \(Format.items(items))")
                .transition(.blurFade)
            }
        case .putBack(let partial):
            StatusLabel(text: partial ? "Partly restored" : "Restored", symbol: "checkmark.circle", tint: Palette.mint,
                        help: partial ? "Some items were put back; the others are no longer in the \(TrashWording.name)."
                                      : "These items were put back where they were.")
                .transition(.blurFade)
        case .emptied:
            StatusLabel(text: "Emptied from \(TrashWording.name)", symbol: "trash.slash", tint: Palette.tertiary,
                        help: "These items are no longer in the \(TrashWording.name): it was emptied, or they were moved out of it.")
                .transition(.blurFade)
        case .notApplicable:
            EmptyView()
        }
    }
}

private struct StatusLabel: View {
    let text: String
    let symbol: String
    let tint: Color
    let help: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(TypeScale.caption)
            .foregroundStyle(tint)
            .lineLimit(1)
            .help(help)
    }
}

/// The module's tile, with a small marker for what happened (moved to the Trash, put back).
private struct HistoryKindBadge: View {
    let module: ModuleID
    let kind: HistoryKind

    var body: some View {
        let style = ModuleStyle.of(module)
        IconTile(symbol: style.symbol, accent: style.accent, size: 32)
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge.symbol)
                        .font(TypeScale.badge)
                        .foregroundStyle(Palette.backgroundTop)
                        .frame(width: 15, height: 15)
                        .background(Circle().fill(badge.tint))
                        .overlay(Circle().strokeBorder(Palette.backgroundTop.opacity(0.6), lineWidth: 1))
                        .offset(x: 4, y: 4)
                }
            }
            .accessibilityHidden(true)
    }

    private var badge: (symbol: String, tint: Color)? {
        switch kind {
        case .movedToTrash: ("trash.fill", Palette.amber)
        case .putBack: ("arrow.uturn.backward", Palette.mint)
        case .other: nil
        }
    }
}
