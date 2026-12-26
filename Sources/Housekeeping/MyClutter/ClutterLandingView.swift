import SwiftUI

/// A compact hero like the shared landing: layered tiles, the name and one-line claim, short pills, the folder to
/// look in (one glass menu), then Scan.
struct ClutterLandingView: View {
    let model: ClutterModel
    let flow: ModuleFlow
    @Environment(\.reduceMotionEffective) private var reduceMotion

    /// Short pills instead of the four feature sentences (design v2: less text).
    private static let pills: [(symbol: String, text: String)] = [
        ("doc.badge.clock", "Large & old"), ("square.on.square", "Exact duplicates"),
        ("photo.on.rectangle.angled", "Look-alike photos"), ("arrow.down.circle", "Downloads by source"),
    ]

    var body: some View {
        let style = ModuleStyle.of(.myClutter)
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            HeroTileFan(symbol: style.symbol, behind: ["square.on.square", "photo.on.rectangle.angled"], accent: style.accent)
            .accessibilityHidden(true)
            .padding(.vertical, Metrics.control)
            .staggeredAppear(0)
            VStack(spacing: Metrics.inset) {
                Text(style.title).font(TypeScale.page).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text(style.claim)
                    .font(TypeScale.lead)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, Metrics.inner)
            .staggeredAppear(1)
            Pills(pills: Self.pills, accent: style.accent)
                .padding(.top, Metrics.card)
                .staggeredAppear(2)
            target(accent: style.accent)
                .padding(.top, Metrics.inner)
                .staggeredAppear(3)
            ScanButton { flow.startScan() }
                .padding(.top, Metrics.gap)
                .staggeredAppear(4)
            Spacer(minLength: 16)
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, Metrics.compact)
        .frame(maxWidth: .infinity)
    }

    /// "Look in <folder>" as one glass menu: Home, the chosen folder, or Choose Folder…
    private func target(accent: Color) -> some View {
        VStack(spacing: Metrics.control) {
            Menu {
                Toggle(isOn: Binding(get: { model.isHomeTarget }, set: { if $0 { model.useHome() } })) {
                    Label("Home Folder", systemImage: "house")
                }
                if !model.isHomeTarget {
                    Toggle(isOn: .constant(true)) { Label(model.targetDisplay, systemImage: "folder") }
                }
                Divider()
                Button("Choose Folder…") { model.chooseTarget() }
            } label: {
                Label {
                    Text("Look in ").foregroundStyle(Palette.secondary)
                        + Text(model.targetDisplay).fontWeight(.semibold)
                        + Text("  \(Image(systemName: "chevron.up.chevron.down"))").font(TypeScale.fine).foregroundStyle(Palette.tertiary)
                } icon: {
                    Image(systemName: model.isHomeTarget ? "house" : "folder").foregroundStyle(accent)
                }
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .menuStyle(.button)
            .buttonStyle(SecondaryButtonStyle())
            .fixedSize()
            .frame(maxWidth: 560)
            .help("Choose the folder File Explorer scans")
            .accessibilityLabel("Folder to scan")
            .accessibilityValue(model.targetDisplay)
            .accessibilityHint("Opens a menu to use your Home folder or choose another folder")
            Label("Read-only scan · review files before moving anything", systemImage: "checkmark.shield")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
            if let error = model.targetError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.warning)
                    .multilineTextAlignment(.center)
                    .transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: model.isHomeTarget)
        .animation(reduceMotion ? nil : Motion.spring, value: model.targetError)
    }
}

/// Features as small quiet pills; two rows when one doesn't fit.
private struct Pills: View {
    let pills: [(symbol: String, text: String)]
    let accent: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(pills[...])
            VStack(spacing: Metrics.compact) {
                row(pills.prefix((pills.count + 1) / 2))
                row(pills.suffix(pills.count / 2))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ items: ArraySlice<(symbol: String, text: String)>) -> some View {
        HStack(spacing: Metrics.compact) {
            ForEach(Array(items), id: \.text) { pill in
                HStack(spacing: Metrics.inset) {
                    Image(systemName: pill.symbol).foregroundStyle(accent).accessibilityHidden(true)
                    Text(pill.text).foregroundStyle(Palette.cream.opacity(0.86))
                }
                .font(TypeScale.label)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 11)
                .padding(.vertical, Metrics.inset)
                .background(Capsule().fill(Palette.cream.opacity(0.07)))
                .overlay(Capsule().strokeBorder(Palette.cream.opacity(0.09), lineWidth: 0.75))
            }
        }
    }
}
