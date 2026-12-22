import AppKit
import HousekeepingCore
import SwiftUI

/// Settings › Scanning: which parts Smart Care runs, when it last ran, and (M22) Cleanup's ages and project folders.
struct ScanningSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        SettingsPages(pages: ["Smart Care", "Cleanup", "Project folders"]) { page in
            switch page {
            case "Cleanup": CleanupAgeSettings()
            case "Project folders": ProjectFolderSettings()
            default:
                SettingsCard("Smart Care checks",
                             footer: "The checks run together. Only items marked safe are preselected, and privacy traces and startup items are only counted: you act on them in Protection and Performance.") {
                    ForEach(SmartCarePart.allCases) { part in
                        if part != SmartCarePart.allCases.first { SettingsHairline() }
                        HStack(spacing: Metrics.inner) {
                            Image(systemName: part.symbol)
                                .foregroundStyle(part.accent)
                                .frame(width: 20)
                                .symbolEffect(.bounce, value: reduceMotion ? false : isOn(part))
                                .accessibilityHidden(true)
                            SettingsToggle(part.title, detail: part.explanation, isOn: binding(part))
                        }
                    }
                    SettingsHairline()
                    SettingsRow("Last run") {
                        Text(lastRun).font(TypeScale.body).foregroundStyle(Palette.secondary)
                    }
                }
            }
        }
    }

    private func isOn(_ part: SmartCarePart) -> Bool { model.settings.smartCareParts.contains(part) }

    private func binding(_ part: SmartCarePart) -> Binding<Bool> {
        Binding(get: { isOn(part) }, set: { on in
            model.updateSettings { settings in
                if on { settings.smartCareParts.insert(part) } else { settings.smartCareParts.remove(part) }
            }
        })
    }

    private var lastRun: String {
        guard let date = model.settings.lastSmartCare else { return "Never" }
        return date.formatted(date: .abbreviated, time: .shortened)
            + " (" + date.formatted(.relative(presentation: .named)) + ")"
    }
}

/// M22: how long developer files must sit unused before Cleanup, Smart Care and the menu-bar clean tick them.
private struct CleanupAgeSettings: View {
    @Environment(AppModel.self) private var model
    private static let choices = [7, 14, 30, 60, 90, 180, 365]

    var body: some View {
        let c = model.settings.cleanup
        SettingsCard("When Cleanup ticks developer files",
                     footer: "A tick is only a suggestion: nothing goes to the \(TrashWording.name) until you confirm. Cleanup, Smart Care and the menu-bar clean all follow these. Nothing in a project you're working on is ticked: a terminal or tool running in it, or an editor that opened it in the last week.") {
            SettingsRow("Xcode build data", detail: "Ticked when the project wasn't built for this long.") {
                picker(c.buildDataDays) { $0.buildDataDays = $1 }
            }
            SettingsHairline()
            SettingsRow("Device support files", detail: "Ticked when that system version wasn't used for this long.") {
                picker(c.deviceSupportDays) { $0.deviceSupportDays = $1 }
            }
            SettingsHairline()
            SettingsRow("Old project dependencies",
                        detail: "Ticked when nothing in the project changed for this long. Off: they're listed, never ticked.") {
                HStack(spacing: Metrics.compact) {
                    picker(c.dependencyDays, isEnabled: c.tickDependencies) { $0.dependencyDays = $1 }
                    Toggle("Tick old project dependencies", isOn: Binding(
                        get: { model.settings.cleanup.tickDependencies },
                        set: { on in model.updateSettings { $0.cleanup.tickDependencies = on } }))
                        .labelsHidden().toggleStyle(.switch)
                }
            }
        }
    }

    private func picker(_ days: Int, isEnabled: Bool = true,
                        set: @escaping (inout CleanupSettings, Int) -> Void) -> some View {
        ThresholdPicker(label: "After", value: days, options: Self.choices, text: { "\($0) days" },
                        isEnabled: isEnabled) { new in model.updateSettings { set(&$0.cleanup, new) } }
    }
}

/// M22: where Old Project Dependencies looks. No folders: the home folder, as before.
private struct ProjectFolderSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let folders = model.settings.cleanup.projectFolders
        SettingsCard("Where to look for projects",
                     footer: "HouseKeeper looks up to three folders down for projects. Add folders to look only in them; with none, it looks in your home folder. Without Full Disk Access it skips Desktop, Documents and Downloads.") {
            if folders.isEmpty {
                Label("Your home folder", systemImage: "house").font(TypeScale.body).foregroundStyle(Palette.secondary)
            }
            ForEach(folders, id: \.self) { path in
                if path != folders.first { SettingsHairline() }
                HStack {
                    Label(Format.path(path, roots: model.roots), systemImage: "folder")
                        .font(TypeScale.body).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button {
                        model.updateSettings { $0.cleanup.projectFolders.removeAll { $0 == path } }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Stop looking in \((path as NSString).lastPathComponent)")
                }
            }
            SettingsHairline()
            Button("Add Folder…", action: addFolders).buttonStyle(SecondaryButtonStyle())
        }
    }

    private func addFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.directoryURL = model.roots.home
        guard panel.runModal() == .OK else { return }
        model.updateSettings { settings in
            for url in panel.urls where !settings.cleanup.projectFolders.contains(url.path) {
                settings.cleanup.projectFolders.append(url.path)
            }
        }
    }
}
