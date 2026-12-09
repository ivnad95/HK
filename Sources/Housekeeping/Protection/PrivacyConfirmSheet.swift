import HousekeepingCore
import SwiftUI

/// The one confirmation before privacy files move: count, size, destination, and Quit / Skip
/// for every selected browser that's still open.
struct PrivacyConfirmSheet: View {
    let model: ProtectionModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let plan = model.pendingTrash ?? PrivacyCleaner.Plan()
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                IconTile(symbol: "trash", accent: Palette.amber, size: 48, prominent: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Move \(Format.items(plan.count)) to the \(TrashWording.name)?")
                        .font(TypeScale.title)
                        .accessibilityAddTraits(.isHeader)
                    Text(Format.bytes(plan.bytes))
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .monospacedDigit()
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionCaption("What moves").padding(.leading, 4)
                let rows = plan.traces.map { (id: $0.id, title: $0.title, detail: BrowserCatalog.info($0.browser).name, bytes: $0.bytes) }
                    + plan.recent.map { (id: $0.id, title: $0.kind.title, detail: "Recent items", bytes: $0.bytes) }
                VStack(spacing: 0) {
                    ForEach(rows.prefix(8), id: \.id) { row($0.title, detail: $0.detail, $0.bytes) }
                    if rows.count > 8 {
                        Text("and \(rows.count - 8) more")
                            .font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                    }
                }
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.cream.opacity(0.06)))
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("What moves")
            ForEach(plan.blocked.keys.sorted { $0.rawValue < $1.rawValue }, id: \.self) { browser in
                blockedRow(browser, count: plan.blocked[browser]?.count ?? 0)
            }
            Label("Nothing is deleted. Undo puts everything back until you empty the \(TrashWording.name). Saved passwords are never touched.",
                  systemImage: "arrow.uturn.backward.circle")
                .font(TypeScale.body)
                .foregroundStyle(Palette.mint)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { model.pendingTrash = nil }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Move to \(TrashWording.name)") { model.confirmTrash(UserConfirmation()) }
                    .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(plan.count == 0 || !plan.blocked.isEmpty)
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: plan.blocked.keys.sorted { $0.rawValue < $1.rawValue })
        .m5SheetChrome(width: 500)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Confirm Move to \(TrashWording.name)")
    }

    private func row(_ title: String, detail: String, _ bytes: Int64) -> some View {
        HStack(spacing: 10) {
            Text(title).lineLimit(1)
            Badge(text: detail)
            Spacer()
            Text(Format.bytes(bytes))
                .font(TypeScale.bodyEmphasis)
                .monospacedDigit()
                .frame(width: 76, alignment: .trailing)
        }
        .font(TypeScale.body)
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .accessibilityElement(children: .combine)
    }

    /// An open browser holds its files back: Quit (it may ask to save tabs) or Skip it.
    private func blockedRow(_ browser: BrowserID, count: Int) -> some View {
        let name = BrowserCatalog.info(browser).name
        return HStack(spacing: 10) {
            IconTile(symbol: "exclamationmark", accent: Palette.warning, size: 24)
            Text("\(name) is open, so its \(Format.items(count)) can't move yet.")
                .font(TypeScale.body)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if model.quitting.contains(browser) {
                WorkingLabel("Quitting \(name)…").font(TypeScale.caption.weight(.medium))
            } else {
                HStack(spacing: 8) {
                    Button("Quit \(name)") { model.quit(browser) }.buttonStyle(SecondaryButtonStyle())
                    Button("Skip") { model.skip(browser) }.buttonStyle(SecondaryButtonStyle())
                }
                .fixedSize() // the message wraps, never the button titles
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.warning.opacity(0.08)))
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }
}
