import SwiftUI

/// A choice among a few values as a glass capsule that opens a menu ("every 7 days", "Cleanup"): the app's own look
/// in place of the stock popup button (M24). The menu itself is native, so the keyboard and VoiceOver work as they do
/// for a popup. Shows `options`, plus the current value when it isn't among them (a setting from an older build).
/// On macOS 26 the capsule is Liquid Glass in its own `GlassGroup`: a new choice morphs the capsule to the width
/// of its text (D6); the menu itself is AppKit's and opens as every menu does. Before 26 the capsule is unchanged.
struct ChoiceMenu<Value: Hashable>: View {
    let label: String
    let value: Value
    let options: [Value]
    let text: (Value) -> String
    var isEnabled = true
    let onChange: (Value) -> Void
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        GlassGroup { menu }
            // Liquid Glass only: the capsule's width follows the text (the fallback keeps its instant resize).
            .animation(reduceMotion || !GlassSupport.isLiquid ? nil : Motion.snappy, value: text(value))
    }

    private var menu: some View {
        Menu {
            Picker(label, selection: Binding(get: { value }, set: { onChange($0) })) {
                ForEach(options + (options.contains(value) ? [] : [value]), id: \.self) { option in
                    Text(text(option)).tag(option)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: Metrics.inset) {
                Text(text(value))
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : Motion.snappy, value: text(value))
                Image(systemName: "chevron.up.chevron.down")
                    .font(TypeScale.badge)
                    .foregroundStyle(Palette.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(SecondaryButtonStyle(compact: true))
        .fixedSize()
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityLabel(label)
        .accessibilityValue(text(value))
    }
}
