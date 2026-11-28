import SwiftUI

/// A facet as a quiet menu chip inside the glass column ("Any size ⌄"). It lights up in amber while it narrows
/// the list. The menu holds a native inline picker, so VoiceOver and the keyboard work as with a pop-up button.
struct FacetMenu<Value: Hashable>: View {
    let name: String
    let symbol: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var prefix = ""

    var body: some View {
        let title = options.first { $0.value == selection }?.title ?? ""
        let active = options.first?.value != selection
        Menu {
            Picker(name, selection: $selection) {
                ForEach(options, id: \.title) { Text($0.title).tag($0.value) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label(prefix + (prefix.isEmpty ? title : title.lowercased()), systemImage: symbol)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(QuietChipStyle(active: active))
        .fixedSize()
        .accessibilityLabel(name)
        .accessibilityValue(title)
    }
}

/// A capsule with a quiet fill (it sits inside a glass column, so no glass), amber while active.
private struct QuietChipStyle: ButtonStyle {
    let active: Bool
    func makeBody(configuration: Configuration) -> some View {
        QuietChip(active: active, pressed: configuration.isPressed) {
            HStack(spacing: Metrics.inset) {
                configuration.label
                Image(systemName: "chevron.down").font(TypeScale.badge).foregroundStyle(Palette.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct QuietChip<Content: View>: View {
    let active: Bool
    let pressed: Bool
    @ViewBuilder let content: () -> Content
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        content()
            .font(TypeScale.body)
            .foregroundStyle(active ? Palette.cream : Palette.cream.opacity(0.85))
            .padding(.horizontal, Metrics.inner)
            .padding(.vertical, Metrics.inset)
            .background(Capsule().fill(active ? Palette.amber.opacity(0.14) : Palette.cream.opacity(hovering ? 0.10 : 0.07)))
            .overlay(Capsule().strokeBorder(active ? Palette.amber.opacity(0.45) : Palette.cream.opacity(0.10), lineWidth: 0.5))
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .contentShape(Capsule())
            .onHover { inside in Motion.perform(reduceMotion, Motion.quick) { hovering = inside } }
            .animation(reduceMotion ? nil : Motion.quick, value: pressed)
    }
}

/// A filter toggle drawn as a capsule chip (a quiet fill: it sits inside a glass column).
/// It stays a Toggle for accessibility; the check mark bounces when it changes.
struct FilterChipStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { FilterChip(configuration: configuration) }
}

private struct FilterChip: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let on = configuration.isOn
        Button {
            Motion.perform(reduceMotion, Motion.snappy) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: on)
                    .symbolEffectsRemoved(reduceMotion)
                    .foregroundStyle(on ? Palette.amber : Palette.tertiary)
                    .accessibilityHidden(true)
                configuration.label
            }
        }
        .buttonStyle(FilterChipButtonStyle(on: on))
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(on ? "on" : "off")
    }
}

private struct FilterChipButtonStyle: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        QuietChip(active: on, pressed: configuration.isPressed) { configuration.label }
    }
}
