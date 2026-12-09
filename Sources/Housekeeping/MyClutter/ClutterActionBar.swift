import HousekeepingCore
import SwiftUI

/// The review's bottom bar as one glass capsule (the selection with a symbol swap and rolling numbers, then the
/// undo note, or the "one copy always stays" notice when a click was refused) fused with Move to Trash.
struct ClutterActionBar: View {
    let model: ClutterModel
    let flow: ModuleFlow
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let count = flow.selectedCount
        GlassGroup(spacing: Metrics.gap) {
            HStack(spacing: Metrics.inset) {
                HStack(spacing: Metrics.inner) {
                    Image(systemName: count == 0 ? "circle.dashed" : "checkmark.circle.fill")
                        .font(TypeScale.lead)
                        .foregroundStyle(count == 0 ? Palette.tertiary : Palette.amber)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .accessibilityHidden(true)
                    Text(count == 0 ? "Nothing selected" : "\(Format.items(count)) selected · \(Format.bytes(flow.selectedSize))")
                        .font(TypeScale.bodyStrong)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .rollingNumber(Double(flow.selectedSize))
                        .accessibilityLabel("Selection")
                        .accessibilityValue(count == 0 ? "Nothing selected" : "\(Format.items(count)), \(Format.bytes(flow.selectedSize))")
                    Spacer(minLength: 8)
                    note
                }
                .padding(.leading, Metrics.section)
                .padding(.trailing, Metrics.gap)
                .frame(height: 40)
                .glassCapsule()
                Button("Move to \(TrashWording.name)…") { flow.requestTrash(flow.selectedItems) }
                    .buttonStyle(PrimaryButtonStyle())
                    .frame(height: 40)
                    .disabled(count == 0)
                    .accessibilityHint(count == 0 ? "Select files first" : "Asks for confirmation before moving anything")
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: model.notice)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection actions")
    }

    @ViewBuilder private var note: some View {
        if let notice = model.notice {
            Label(notice, systemImage: "info.circle")
                .font(TypeScale.caption.weight(.medium))
                .foregroundStyle(Palette.amber)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(notice)
                .transition(.blurFade)
                .id(notice)
        } else {
            Label("Goes to the \(TrashWording.name), with Undo", systemImage: "arrow.uturn.backward")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.tertiary)
                .lineLimit(1)
                .transition(.blurFade)
        }
    }
}
