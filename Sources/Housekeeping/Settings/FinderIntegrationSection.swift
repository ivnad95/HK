import AppKit
import HousekeepingCore
import SwiftUI

/// Settings › General: Finder Services and Shortcuts actions (M8 integrations).
struct FinderIntegrationSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsCard("Finder and Shortcuts") {
            VStack(alignment: .leading, spacing: Metrics.compact) {
                SettingsToggle("Finder integration",
                               detail: "Adds “Show in Space Lens” and “Find Duplicates in HouseKeeper” for folders, and “Uninstall with HouseKeeper” for apps, to Finder’s right-click menu under Services. They only open HouseKeeper there; nothing is removed until you confirm.",
                               isOn: Binding(
                                   get: { model.settings.finderIntegration },
                                   set: { value in model.updateSettings { $0.finderIntegration = value } }))
                if !model.settings.finderIntegration {
                    VStack(alignment: .leading, spacing: Metrics.inset) {
                        Label("Off: HouseKeeper ignores these requests. Finder keeps listing them until you hide them in System Settings › Keyboard › Keyboard Shortcuts… › Services, under Files and Folders.",
                              systemImage: "eye.slash")
                            .font(TypeScale.caption).foregroundStyle(Palette.warning)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Keyboard Settings") { NSWorkspace.shared.open(Self.keyboardSettingsURL) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    .transition(.opacity)
                }
            }
            SettingsHairline()
            SettingsRow("Shortcuts actions",
                        detail: "Uninstall App, Run Smart Care and Get Free Space. Uninstall App only opens the uninstaller with the app selected; you confirm there.") {
                ShortcutsStatus()
            }
        }
    }

    static let keyboardSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
}

/// Whether this build carries the App Intents metadata Shortcuts reads (`bundle.sh` adds it).
private struct ShortcutsStatus: View {
    private let available = Bundle.main.url(forResource: "Metadata", withExtension: "appintents") != nil

    var body: some View {
        if available {
            Button("Open Shortcuts") { NSWorkspace.shared.open(URL(string: "shortcuts://")!) }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityHint("Opens the Shortcuts app, where HouseKeeper's actions are listed")
        } else {
            Label("Not in this build", systemImage: "exclamationmark.circle")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.tertiary)
                .help("This copy of HouseKeeper was built without the App Intents metadata Shortcuts needs.")
        }
    }
}
