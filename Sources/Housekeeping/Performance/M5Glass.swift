import HousekeepingCore
import SwiftUI

/// Design v2 page shared by the Performance and Protection results (M23 step 4, "one body"): a `PageHeader` with
/// the page's one primary action, the section cards in one scrolling column, and the footer with the scan time and
/// Scan Again. `section` is the model's (set by Smart Care or the autopilot): its card scrolls into view; the first
/// section is the top of the page, so the banners above it stay in view.
struct M5ResultsPage<SectionID: RawRepresentable & CaseIterable & Hashable, Actions: View, Content: View>: View
    where SectionID.RawValue == String {
    let module: ModuleID
    let subtitle: String
    let section: SectionID
    let scannedSeconds: Double?
    let onScanAgain: () -> Void
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let style = ModuleStyle.of(module)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: Metrics.gap) { content }
                    .padding(.horizontal, Metrics.page)
                    .padding(.top, 18) // the header's fade ends here
                    .padding(.bottom, 16)
            }
            .defaultScrollAnchor(.top)
            .onAppear { if section != SectionID.allCases.first { proxy.scrollTo(section.rawValue, anchor: .top) } }
            .onChange(of: section) { _, new in
                Motion.perform(reduceMotion, Motion.screen) { proxy.scrollTo(new.rawValue, anchor: .top) }
            }
        }
        .pageHeader {
            PageHeader(title: style.title, subtitle: subtitle, accent: style.accent) { actions }
        }
        .pageFooter { footer }
    }

    private var footer: some View {
        HStack {
            if let seconds = scannedSeconds {
                Text("Scanned in \(seconds < 0.1 ? "under 0.1" : seconds.formatted(.number.precision(.fractionLength(1)))) s · nothing changes until you confirm")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .monospacedDigit()
            }
            Spacer()
            Button(action: onScanAgain) {
                Label("Scan Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(LinkButtonStyle())
            .font(TypeScale.caption.weight(.medium))
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, 10)
    }
}

/// The heading of a section on the page: the caption, a count badge, an optional warning glyph (what it means goes
/// to VoiceOver), the section's actions on the right, and one quiet line of explanation under it.
struct M5SectionHeading<Trailing: View>: View {
    let title: String
    var detail: String?
    var note: String?
    var badge: (symbol: String, tint: Color, label: String)?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                SectionCaption(title)
                if let detail, !detail.isEmpty { Badge(text: detail) }
                if let badge {
                    Image(systemName: badge.symbol)
                        .font(TypeScale.captionStrong)
                        .foregroundStyle(badge.tint)
                        .help(badge.label)
                        .accessibilityLabel(badge.label)
                }
                Spacer(minLength: 8)
                trailing
            }
            if let note {
                Text(note)
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10) // lines up with the text in the rows below
    }
}

/// A section as a glass card: its heading, then its rows (the module's own row views) or an empty state.
struct M5SectionCard<Trailing: View, Content: View>: View {
    let id: String
    let title: String
    var detail: String?
    var note: String?
    var badge: (symbol: String, tint: Color, label: String)?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            M5SectionHeading(title: title, detail: detail, note: note, badge: badge) { trailing }
            content
        }
        .padding(Metrics.gap)
        .frame(maxWidth: .infinity, alignment: .leading)
        .m5Panel()
        .id(id)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

extension View {
    /// A glass card (radius 22, clipped), like the review columns.
    func m5Panel(tint: Color? = nil) -> some View {
        clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .glassSurface(cornerRadius: Metrics.cardRadius, tint: tint)
    }

    /// Fades a scroll view's top and bottom edges, so content slides away softly instead of being cut off.
    func m5ScrollFade(_ length: CGFloat = 14) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: length)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: length)
            }
        }
    }

    /// A glass card that can be checked: a faint wash of the module accent that strengthens under the pointer
    /// (M26 D5, as `StatTile`), an amber rim and a warm tint when `selected`, the shared hover glow.
    func m5Card(accent: Color, selected: Bool) -> some View {
        modifier(M5Card(accent: accent, selected: selected))
    }
}

private struct M5Card: ViewModifier {
    let accent: Color
    let selected: Bool
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
        content
            .accentWash(accent, lit: hovering, cornerRadius: Metrics.cardRadius)
            .glassSurface(cornerRadius: Metrics.cardRadius, tint: selected ? Palette.amber.opacity(0.10) : nil)
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [Palette.amber.opacity(0.70), Palette.amber.opacity(0.22)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .opacity(selected ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .animation(reduceMotion ? nil : Motion.snappy, value: selected)
            .contentShape(shape)
            .cardHover(accent)
            .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
    }
}

