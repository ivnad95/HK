import SwiftUI

/// A small count or size capsule ("2.1 GB", "3"). Rolls to new values.
struct Badge: View {
    let text: String
    var tint: Color = Palette.cream
    /// The figure in the text, so the digits roll in the right direction (M25); without it they still roll.
    var value: Double? = nil
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Text(text)
            .font(TypeScale.micro)
            .fontDesign(.rounded)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .contentTransition(reduceMotion ? .identity : value.map { .numericText(value: $0) } ?? .numericText()) // M24: "13 GB" rolls to "20 GB"
            .animation(reduceMotion ? nil : Motion.snappy, value: text)
            // Accent text on a fill of the same accent fails contrast; the fill carries the tint (M22 CT-3).
            .foregroundStyle(tint == Palette.cream ? Palette.secondary : Palette.cream)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5) // tuned
            .background(Capsule().fill(tint.opacity(tint == Palette.cream ? 0.09 : 0.16)))
    }
}

/// A quiet section heading: small caps, tertiary. DESIGN-v2 calls it `SectionLabel`; that name is still taken by a
/// private type in SmartCare/SmartCareResultsView.swift (a redeclaration in the same module), so it's `SectionCaption`.
struct SectionCaption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(TypeScale.micro)
            .textCase(.uppercase)
            .tracking(0.9)
            .foregroundStyle(Palette.tertiary)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}
