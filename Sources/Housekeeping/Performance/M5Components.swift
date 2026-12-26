import AppKit
import HousekeepingCore
import SwiftUI

/// Landing page of Performance and Protection: the compact hero of design v2, the same as the shared `LandingView`
/// (layered tiles, title, one-line claim, features as small pills, Scan). Its tiles and pills are private there,
/// so this folder has its own copies below.
struct M5Landing: View {
    let module: ModuleID
    let onScan: () -> Void

    var body: some View {
        let style = ModuleStyle.of(module)
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            HeroTileFan(symbol: style.symbol, behind: style.features.map(\.symbol), accent: style.accent)
                .staggeredAppear(0)
            VStack(spacing: 6) {
                Text(style.title).font(TypeScale.page).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text(style.claim)
                    .font(TypeScale.lead)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, Metrics.gap)
            .staggeredAppear(1)
            M5FeaturePills(pills: Self.pills(module), accent: style.accent)
                .padding(.top, Metrics.inner)
                .staggeredAppear(2)
            ScanButton(action: onScan)
                .padding(.top, Metrics.section)
                .staggeredAppear(3)
            Spacer(minLength: 16)
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, Metrics.inner)
        .frame(maxWidth: .infinity)
    }

    /// Short feature pills (design v2: less text). The last one says what's safe about acting here.
    static func pills(_ module: ModuleID) -> [(symbol: String, text: String)] {
        switch module {
        case .protection:
            [("safari", "Browser & recent items"), ("wifi", "Wi-Fi networks"), ("lock.shield", "App permissions"),
             ("arrow.uturn.backward.circle", "Undo from the \(TrashWording.name)")]
        default:
            [("wrench.and.screwdriver", "Maintenance"), ("power", "Login & background items"),
             ("exclamationmark.shield", "Unsigned items flagged"), ("checkmark.shield", "Asks before any change")]
        }
    }
}

/// Features as small quiet pills; two rows when one doesn't fit.
private struct M5FeaturePills: View {
    let pills: [(symbol: String, text: String)]
    let accent: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(pills[...])
            VStack(spacing: 8) {
                row(pills.prefix((pills.count + 1) / 2))
                row(pills.suffix(pills.count / 2))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ items: ArraySlice<(symbol: String, text: String)>) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(items), id: \.text) { pill in
                HStack(spacing: 6) {
                    Image(systemName: pill.symbol).foregroundStyle(accent).accessibilityHidden(true)
                    Text(pill.text).foregroundStyle(Palette.cream.opacity(0.86))
                }
                .font(TypeScale.label)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(Palette.cream.opacity(0.07)))
                .overlay(Capsule().strokeBorder(Palette.cream.opacity(0.09), lineWidth: 0.75))
            }
        }
    }
}

/// Short checks (well under the budget) get the shared scanning look without Stop.
struct M5Scanning: View {
    let module: ModuleID
    let path: String
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let style = ModuleStyle.of(module)
        VStack(spacing: 0) {
            Spacer()
            WorkingHero(symbol: style.symbol, tint: style.accent)
            Text("Scanning…") // one word for it in every module (M22 P2-12)
                .font(TypeScale.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 30)
            Text(Format.path(path, roots: model.roots))
                .font(TypeScale.mono)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)
                .padding(.top, 10)
                .accessibilityLabel("Current folder")
                .accessibilityValue(path)
            Badge(text: "Read-only · nothing changes until you confirm", tint: Palette.mint)
                .padding(.top, 12)
            Spacer()
        }
        .padding(40)
        .frame(maxWidth: .infinity)
    }
}

/// Plain checkbox used by M5 lists; locked when the row can't be selected.
struct SelectBox: View {
    let checked: Bool
    let enabled: Bool
    let label: String
    let action: () -> Void
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: enabled ? (checked ? "checkmark.square.fill" : "square") : "lock")
                .font(TypeScale.lead)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .symbolEffect(.bounce, value: reduceMotion ? false : checked)
                .foregroundStyle(enabled ? (checked ? Palette.amber : Palette.secondary) : Palette.tertiary)
                .frame(width: 24, height: 24) // hit target (M22 HT-1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityValue(enabled ? (checked ? "selected" : "not selected") : "locked")
    }
}

/// ⓘ that shows a short local explanation in a popover. Quiet until the pointer is on it.
struct InfoPopoverButton: View {
    let text: String
    @State private var shown = false
    @State private var hovering = false

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle")
                .font(TypeScale.body)
                .foregroundStyle(hovering ? Palette.cream : Palette.tertiary)
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(text)
        .accessibilityLabel("More information")
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(text).font(TypeScale.body).padding(14).frame(width: 300).fixedSize(horizontal: false, vertical: true)
        }
    }
}

enum LiveApps {
    /// Bundle IDs of running apps (read on demand; used for Mail and browser checks).
    @MainActor static var bundleIDs: Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }
}

extension Format {
    static func lastRun(_ date: Date?) -> String {
        guard let date else { return "Never run" }
        if abs(date.timeIntervalSinceNow) < 60 { return "Last run just now" }
        return "Last run " + date.formatted(.relative(presentation: .named))
    }
}
