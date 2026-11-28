import HousekeepingCore
import SwiftUI

extension View {
    /// The M5 sheets' chrome: `sheetChrome(.wide)` (M26 D1). Callers that still pass a width get the wide one.
    func m5SheetChrome(width: CGFloat = Metrics.sheetWidthWide) -> some View {
        sheetChrome(.wide)
    }

    /// A quiet inset block inside a sheet (lists, commands): a fill, never glass on glass.
    func m5SheetInset() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.panel))
    }
}

/// Confirmation for commands that change the system: what happens, the exact commands, and
/// whether macOS will ask for an administrator password.
struct SystemStepConfirmSheet: View {
    let title: String
    let message: String
    var warnings: [String] = []
    let steps: [SystemStep]
    let confirmTitle: String
    /// M8: steps Housekeeper's helper runs (no password prompt).
    var throughHelper: (SystemStep) -> Bool = { _ in false }
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                IconTile(symbol: "terminal", accent: Palette.amber, size: 48, prominent: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(TypeScale.title).accessibilityAddTraits(.isHeader)
                    Text(message)
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(TypeScale.body).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true)
            }
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionCaption("Commands").padding(.leading, 4)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(steps.flatMap(\.commands).enumerated()), id: \.offset) { _, command in
                                Text(command.shellLine).font(TypeScale.mono).textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 110)
                    .m5SheetInset()
                }
            }
            let asksPassword = steps.contains { $0.needsAdmin && !throughHelper($0) }
            let usesHelper = steps.contains(where: throughHelper)
            if asksPassword || usesHelper {
                VStack(alignment: .leading, spacing: 6) {
                    if asksPassword {
                        Label("macOS will ask for an administrator password.", systemImage: "person.badge.key")
                    }
                    if usesHelper {
                        Label("Housekeeper's helper runs \(steps.allSatisfy(throughHelper) ? "this" : "part of this") as administrator, without a password prompt.",
                              systemImage: "checkmark.shield")
                    }
                }
                .font(TypeScale.body)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", action: onCancel).buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(confirmTitle, action: onConfirm).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
        .sheetChrome(.wide)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Confirm: \(title)")
    }
}
