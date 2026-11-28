import HousekeepingCore
import SwiftUI

/// The menu-bar companion (SPEC §2.8, M11 live dashboard, M13 redesign): an opaque deep-teal window with disk (and
/// Clean), memory (and the apps using the most), network speed, the Trash, external drives and Smart Care. Shown per
/// Settings › Menu.
struct MenuBarScene: Scene {
    let model: AppModel

    var body: some Scene {
        MenuBarExtra(isInserted: Binding(
            get: { model.settings.menuBar.showMenuBarExtra },
            set: { value in
                guard value != model.settings.menuBar.showMenuBarExtra else { return }
                model.updateSettings { $0.menuBar.showMenuBarExtra = value }
            })) {
            CompanionMenuContent(model: model)
        } label: {
            MenuBarIconLabel(model: model)
        }
        .menuBarExtraStyle(.window)
    }

    static func icon(_ model: AppModel) -> CompanionPolicy.MenuBarIcon {
        let companion = model.companion
        let status = companion?.status
        // M25: busy while the app scans, cleans or empties anywhere, not only while Quick Clean works.
        return CompanionPolicy.icon(busy: (companion?.cleaner.clean.isBusy ?? false) || model.activity != nil,
                                   disk: model.diskSpace.disk ?? status?.disk,
                                   memory: status?.memory ?? .unknown,
                                   trash: model.diskSpace.trash ?? status?.trash,
                                   alerts: model.settings.notifications)
    }
}

/// The status item's image. M23: the icon follows the Mac: busy while the app works, a badge while the disk is nearly
/// full, memory pressure is critical or the Trash is over its alert threshold. M25 pulses the symbol while busy; the
/// busy symbol swap stays the signal, because whether a status item renders symbol effects is unverified (it may be
/// rasterised once), and the pulse is off under Reduce Motion either way.
private struct MenuBarIconLabel: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        let icon = MenuBarScene.icon(model)
        let reduceMotion = systemReduceMotion || model.settings.reduceMotion
        Image(systemName: icon.symbol)
            .symbolEffect(.pulse, isActive: icon == .busy && !reduceMotion)
            .symbolEffectsRemoved(reduceMotion)
            .accessibilityLabel(icon.label)
    }
}

/// Exactly what the `MenuBarExtra` window shows. Development builds' fixture panel (`companion:panel-standin`) hosts
/// this same view, so whatever pins the look has to live in here, not in the app or the main window.
struct CompanionMenuContent: View {
    let model: AppModel

    var body: some View {
        CompanionPopoverHost(model: model)
            // Belt and braces; the host pins the window's appearance itself.
            .preferredColorScheme(CompanionPin.isOn(model) ? .dark : nil)
    }
}
