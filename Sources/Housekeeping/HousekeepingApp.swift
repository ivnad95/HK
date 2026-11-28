import Darwin
import HousekeepingCore
import SwiftUI

/// The product is called Housekeeper. The Swift package, targets, modules and type names keep the internal name
/// "Housekeeping", as do the bundle ID (app.housekeeping.mac), the helper (app.housekeeping.helper), the logger
/// subsystems and the data folder: changing those would lose settings, permissions and the helper's trust.
/// scripts/bundle.sh ships the `Housekeeping` product as the executable `Housekeeper`.
@main
struct HousekeepingApp: App {
    @State private var model: AppModel
    @MainActor static var launchInterval: BenchSignposts.Interval? = BenchSignposts.begin("app.launch")

    init() {
        _ = Self.launchInterval
        let model = AppModel()
        _model = State(initialValue: model)
        // Never materialise iCloud / File Provider placeholders from this process.
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                           IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        // SwiftPM executables launched outside a bundle need an explicit policy to get a Dock icon and menu bar.
        // M6 companion: no Dock icon when the user turned it off (only while the menu-bar icon is shown).
        NSApplication.shared.setActivationPolicy(CompanionModel.activationPolicy(for: model.settings))
    }

    var body: some Scene {
        WindowGroup("Housekeeper", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 980, minHeight: 640)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 720)
        .commands { AppCommands(model: model) } // M26 D10: Go ⌘1–⌘7, ⌃⌘S, ⌘⌫, ⌘Z

        Settings {
            SettingsView()
                .environment(model)
                .preferredColorScheme(.dark)
        }

        MenuBarScene(model: model) // M6 companion
    }
}
