import HousekeepingCore
import SwiftUI

/// Settings › General: Full Disk Access status, always reachable (also after the reminder was closed).
struct FullDiskAccessSetting: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let access = model.access
        VStack(alignment: .leading, spacing: Metrics.control) {
            SettingsRow("Full Disk Access",
                        detail: "Lets scans read Mail, Safari, the \(TrashWording.name) and app data that macOS keeps private. HouseKeeper checks quietly and never asks for anything else on its own.") {
                AccessStatusLabel(status: access.status)
            }
            HStack(spacing: Metrics.compact) {
                Button("Open System Settings") { model.openFullDiskAccessSettings() }
                CheckAgainButton(access: access)
                Spacer()
                if access.dismissed && access.status == .denied {
                    Button("Show Reminder Again") { access.restore() }
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            if access.stillOffAfterCheck {
                Text("Still off. If you just turned it on, quit and reopen HouseKeeper.")
                    .font(TypeScale.caption).foregroundStyle(Palette.warning)
            }
            if let report = access.report {
                DisclosureGroup("What was checked") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(report.probes, id: \.url) { probe in
                            HStack {
                                Text(Format.path(probe.url.path, roots: model.roots))
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(Self.describe(probe.outcome)).foregroundStyle(Palette.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Text("Checked \(report.checkedAt.formatted(date: .omitted, time: .shortened)). Only places that macOS guards without a prompt are read, and nothing is written.")
                            .foregroundStyle(Palette.secondary)
                    }
                    .font(TypeScale.caption)
                    .textSelection(.enabled)
                }
            }
        }
    }

    static func describe(_ outcome: FullDiskAccessProbe.Outcome) -> String {
        switch outcome {
        case .readable: "Readable"
        case .denied: "Refused by macOS"
        case .missing: "Not on this Mac"
        case .skipped(let reason): "Skipped (\(reason))"
        }
    }
}

private struct AccessStatusLabel: View {
    let status: FullDiskAccessStatus

    var body: some View {
        let (text, symbol, tint): (String, String, Color) = switch status {
        case .granted: ("On", "checkmark.shield", Palette.mint)
        case .denied: ("Off", "lock.shield", Palette.warning)
        case .unknown: ("Couldn't tell", "questionmark.circle", Palette.tertiary)
        }
        Label(text, systemImage: symbol)
            .foregroundStyle(tint)
            .accessibilityLabel("Full Disk Access")
            .accessibilityValue(text)
    }
}
