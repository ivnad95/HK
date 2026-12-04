import HousekeepingCore
import SwiftUI

/// The announced release inside Settings › Updates: version, date, requirements, notes and a Download
/// button that opens the page in the browser. Sits inside the form's own container, so it uses a quiet
/// fill rather than glass.
struct ReleaseCardView: View {
    let release: ReleaseInfo
    /// Set when this Mac's macOS is too old: no Download button, an explanation instead.
    let requiredSystem: String?
    let system: SystemVersion
    let onDownload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inner) {
            header
            facts
            if !release.notes.isEmpty { notes }
            footer
        }
        .padding(Metrics.gap)
        .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.cream.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)
            .strokeBorder(tint.opacity(0.28), lineWidth: 0.75))
        .padding(.vertical, Metrics.tight)
        .staggeredAppear(0) // M24
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Housekeeper \(release.version)")
    }

    private var tint: Color { requiredSystem == nil ? Palette.amber : Palette.warning }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.compact) {
            Text("Housekeeper")
                .font(TypeScale.headline)
                .fontDesign(.rounded)
                .foregroundStyle(Palette.secondary)
            Text(release.version)
                .font(TypeScale.cardStat)
                .foregroundStyle(Palette.cream)
                .rollingNumber(Double(release.build ?? "") ?? 0) // a version string; the build number gives the roll its direction
            Spacer(minLength: 8)
            Text(requiredSystem == nil ? "New" : "Needs newer macOS")
                .font(TypeScale.caption.weight(.semibold))
                .foregroundStyle(CompanionInk.onAccent) // dark on a solid fill: about 8:1 (M22 CT-5)
                .padding(.horizontal, Metrics.compact).padding(.vertical, 3)
                .background(Capsule().fill(tint))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var facts: some View {
        HStack(spacing: Metrics.inset) {
            if let build = release.build { Chip(text: "Build \(build)", symbol: "number") }
            if let published = release.published {
                Chip(text: "Released \(published.formatted(date: .abbreviated, time: .omitted))", symbol: "calendar")
            }
            if let minimum = release.minimumSystem {
                Chip(text: "macOS \(minimum) or later", symbol: "desktopcomputer",
                     tint: requiredSystem == nil ? Palette.secondary : Palette.warning)
            }
        }
    }

    /// Plain text (never Markdown); scrolls only when it's long.
    private var notes: some View {
        let text = Text(verbatim: release.notes)
            .font(TypeScale.body)
            .foregroundStyle(Palette.cream.opacity(0.9))
            .lineSpacing(2)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        return ViewThatFits(in: .vertical) {
            text
            ScrollView { text.padding(.trailing, Metrics.inset) }
        }
        .frame(maxHeight: 128)
        .padding(Metrics.control)
        .background(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous).fill(Palette.cream.opacity(0.05)))
        .accessibilityLabel("Release notes")
        .accessibilityValue(release.notes)
    }

    @ViewBuilder private var footer: some View {
        if let requiredSystem {
            Label("This version needs macOS \(requiredSystem) or later; this Mac runs \(system.description). Housekeeper keeps working as it is.",
                  systemImage: "exclamationmark.triangle")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.warning)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: Metrics.inner) {
                Button(action: onDownload) {
                    Label("View release on GitHub", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityLabel("View HouseKeeper Free \(release.version) release on GitHub")
                .accessibilityHint("Opens \(release.downloadURL.host ?? "the download page") in your browser")
                .help(release.downloadURL.absoluteString)
                Text("Opens \(release.downloadURL.host ?? "the download page") in your browser. Housekeeper never downloads or installs updates itself.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
