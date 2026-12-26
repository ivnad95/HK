import SwiftUI

/// The top of every module screen: an optional back button, a small eyebrow (module tile and name), the title
/// (30 pt, or a hero number), a quiet subtitle, and glass actions on the right. Use `.pageHeader { … }` on a
/// screen's scroll view so the content scrolls under it.
struct PageHeader<Title: View, Actions: View>: View {
    var subtitle: String?
    /// A short working phrase after the subtitle ("measuring sizes…"); only it sweeps (M25).
    var workingNote: String?
    let accent: Color
    var eyebrow: (symbol: String, text: String)?
    var onBack: (() -> Void)?
    var backLabel = "Back"
    let title: Title
    let actions: Actions
    @Environment(\.headerSwitcher) private var switcher

    init(subtitle: String? = nil, accent: Color, eyebrow: (symbol: String, text: String)? = nil,
         onBack: (() -> Void)? = nil, backLabel: String = "Back", workingNote: String? = nil,
         @ViewBuilder title: () -> Title, @ViewBuilder actions: () -> Actions) {
        self.subtitle = subtitle
        self.workingNote = workingNote
        self.accent = accent
        self.eyebrow = eyebrow
        self.onBack = onBack
        self.backLabel = backLabel
        self.title = title()
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Metrics.gap) {
            VStack(alignment: .leading, spacing: 3) {
                if let eyebrow {
                    HStack(spacing: 7) {
                        IconTile(symbol: eyebrow.symbol, accent: accent, size: 18)
                        SectionCaption(eyebrow.text)
                    }
                    .padding(.bottom, Metrics.pair)
                    .accessibilityElement(children: .combine)
                }
                HStack(spacing: Metrics.inner) {
                    if let onBack { PageBackButton(label: backLabel, action: onBack) }
                    title
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .accessibilityAddTraits(.isHeader)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .truncationMode(.tail)
                        .help(subtitle) // the full line when it's cut (M22 TS-3)
                }
                if let workingNote {
                    Text(workingNote)
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                        .workingText()
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            GlassGroup(spacing: Metrics.control) {
                HStack(spacing: Metrics.control) {
                    if let switcher {
                        // The slot for the module's switcher: a hidden copy reserves the room and reports where
                        // it is; the module draws the real control over it (M26 D10).
                        switcher.hidden()
                            .anchorPreference(key: HeaderSwitcherSlot.self, value: .bounds) { $0 }
                    }
                    actions
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, Metrics.page)
        .padding(.top, Metrics.compact)
        .padding(.bottom, Metrics.inset)
    }
}

extension PageHeader where Title == Text {
    init(title: String, subtitle: String? = nil, accent: Color, eyebrow: (symbol: String, text: String)? = nil,
         onBack: (() -> Void)? = nil, backLabel: String = "Back", workingNote: String? = nil,
         @ViewBuilder actions: () -> Actions) {
        self.init(subtitle: subtitle, accent: accent, eyebrow: eyebrow, onBack: onBack, backLabel: backLabel, workingNote: workingNote,
                  title: { Text(title).font(TypeScale.page) }, actions: actions)
    }
}

extension EnvironmentValues {
    /// A control that outlives a module's screens but belongs in each screen's header, first among the actions
    /// (M26 D10: the Applications tab switcher, so all seven modules start their content at the same y). The
    /// header lays out a hidden copy and publishes the slot's frame as `HeaderSwitcherSlot`; the module positions
    /// the one real control over it (`ApplicationsView`), so its selection glides across screen changes.
    @Entry var headerSwitcher: AnyView?
}

/// Where the visible header laid out its switcher slot; nil on screens without a header.
struct HeaderSwitcherSlot: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// A round glass back button (⌘[).
struct PageBackButton: View {
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(TypeScale.bodyStrong)
                .foregroundStyle(hovering ? Palette.cream : Palette.secondary)
                .frame(width: 34, height: 34)
                .glassCircle(interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .keyboardShortcut("[", modifiers: .command)
        .help(label)
        .accessibilityLabel(label)
    }
}

extension View {
    /// Puts `header` above this screen's content, whose top edge fades out under it as it scrolls.
    ///
    /// DESIGN-v2 asked for a macOS 26 safe-area bar with a soft scroll-edge effect. On this Mac (macOS 27.2) that
    /// left scrolled cards fully legible behind the title, so every macOS version uses the fade mask; the soft
    /// edge style is still set where it exists.
    func pageHeader<Header: View>(@ViewBuilder _ header: () -> Header) -> some View {
        modifier(PageHeaderBar(header: header()))
    }
}

private struct PageHeaderBar<Header: View>: ViewModifier {
    let header: Header
    /// Scroll content starts this far below the header, so the fade never touches it at rest.
    static var fade: CGFloat { 10 }

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            header
            softEdge(content).scrollBounceBehavior(.basedOnSize).mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fade)
                    Rectangle()
                }
            }
        }
    }

    @ViewBuilder private func softEdge(_ content: Content) -> some View {
        if GlassSupport.isLiquid, #available(macOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

extension View {
    /// Puts `footer` below this screen's content, whose lower edge fades out above it. A plain row, not a bar the
    /// content scrolls under: small caption text over scrolled content stays hard to read even with the soft edge.
    func pageFooter<Footer: View>(@ViewBuilder _ footer: () -> Footer) -> some View {
        VStack(spacing: 0) {
            mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
                }
            }
            footer()
        }
    }
}
