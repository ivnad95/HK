import HousekeepingCore
import SwiftUI

/// Confirmation before Put Back: what comes back, from which action, and to where.
struct PutBackSheet: View {
    let model: HistoryModel
    let pending: HistoryModel.PendingPutBack
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entry = pending.entry
        let style = ModuleStyle.of(entry.module)
        VStack(alignment: .leading, spacing: Metrics.header) {
            HStack(spacing: Metrics.gap) {
                IconTile(symbol: "arrow.uturn.backward", accent: Palette.mint, size: 48, prominent: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Put back \(Format.items(pending.items.count))?")
                        .font(TypeScale.title)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(Format.bytes(pending.bytes)) · from the \(TrashWording.name) to where they were")
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .monospacedDigit()
                }
            }
            HStack(spacing: Metrics.compact) {
                IconTile(symbol: style.symbol, accent: style.accent, size: 20)
                Text("\(style.title) · \(entry.displayAction) · \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(TypeScale.body)
            .foregroundStyle(Palette.secondary)
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: Metrics.inset) {
                SectionCaption("Comes back").padding(.leading, Metrics.tight)
                VStack(spacing: 0) {
                    ForEach(pending.items.prefix(6)) { item in
                        HStack(spacing: Metrics.control) {
                            Text(displayPath(item.original))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(Format.bytes(item.bytes))
                                .font(TypeScale.bodyEmphasis)
                                .monospacedDigit()
                                .foregroundStyle(Palette.secondary)
                        }
                        .font(TypeScale.body)
                        .padding(.horizontal, Metrics.inner)
                        .frame(minHeight: 32)
                        .accessibilityElement(children: .combine)
                    }
                    if pending.items.count > 6 {
                        Text("and \(Format.items(pending.items.count - 6)) more")
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Metrics.inner)
                            .padding(.vertical, Metrics.inset)
                    }
                }
                .padding(.vertical, Metrics.tight)
                .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.panel))
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Comes back")
            if pending.items.count < entry.count {
                Label("\(Format.items(entry.count - pending.items.count)) from this action are no longer in the \(TrashWording.name).",
                      systemImage: "info.circle")
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.secondary)
            }
            Label("Nothing is overwritten. If something else is in an item's place now, or its folder is gone, that item stays in the \(TrashWording.name).",
                  systemImage: "checkmark.shield")
                .font(TypeScale.body)
                .foregroundStyle(Palette.mint)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Metrics.control) {
                Spacer()
                Button("Cancel") { model.pendingPutBack = nil; dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Put Back") { model.confirmPutBack() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .sheetChrome() // M26 D1
    }

    /// `~/…` for paths in the home folder. The ledger keeps resolved paths, so the home folder is
    /// also matched after resolving symlinks (e.g. `/tmp` → `/private/tmp` under a fixture root).
    private func displayPath(_ path: String) -> String {
        let home = app.roots.home.path
        for prefix in [home, PathUtils.realPath(home) ?? home] where path == prefix || path.hasPrefix(prefix + "/") {
            return "~" + path.dropFirst(prefix.count)
        }
        return path
    }
}
