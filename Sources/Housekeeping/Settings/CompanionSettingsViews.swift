import HousekeepingCore
import SwiftUI

/// Settings › Notifications: one row per notification, with its threshold where SPEC §2.8 has one.
/// macOS asks for permission the first time one is turned on, never earlier.
struct NotificationSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let n = model.settings.notifications
        SettingsPages(pages: ["Reminders", "System alerts"]) { page in
            if let poster = model.companion?.notifications {
                SettingsCard {
                    PermissionRow(poster: poster, anyOn: n.smartCareReminder || n.trashTooLarge || n.lowDiskSpace
                        || n.lowMemory || n.driveConnected)
                }
            }
            SettingsCard("Alerts",
                         footer: "HouseKeeper checks about once a minute while it's running, in the menu bar or with a window open. Each alert waits before repeating, so the same news never arrives every minute.") {
                if page == "Reminders" {
                    AlertRow(symbol: "sparkles", tint: Palette.amber, title: "Smart Care reminder",
                             detail: "When Smart Care hasn't run for a while.", isOn: binding(\.smartCareReminder)) {
                        ThresholdPicker(label: "Every", value: n.smartCareReminderDays, options: [3, 7, 14, 30],
                                        text: { "\($0) days" }, isEnabled: n.smartCareReminder) { days in
                            model.updateSettings { $0.notifications.smartCareReminderDays = days }
                        }
                    }
                    SettingsHairline()
                    AlertRow(symbol: "trash", tint: Palette.mint, title: "\(TrashWording.name) is getting big",
                             detail: "When the \(TrashWording.name) holds more than this.", isOn: binding(\.trashTooLarge)) {
                        ThresholdPicker(label: "Over", value: n.trashThresholdBytes, options: gigabytes([1, 2, 5, 10]),
                                        text: Format.bytes, isEnabled: n.trashTooLarge) { bytes in
                            model.updateSettings { $0.notifications.trashThresholdBytes = bytes }
                        }
                    }
                } else {
                    AlertRow(symbol: "internaldrive", tint: CompanionTint.disk, title: "Low disk space",
                             detail: "When free space on the startup disk drops below this.", isOn: binding(\.lowDiskSpace)) {
                        ThresholdPicker(label: "Under", value: n.lowDiskThresholdBytes, options: gigabytes([10, 20, 50, 100]),
                                        text: Format.bytes, isEnabled: n.lowDiskSpace) { bytes in
                            model.updateSettings { $0.notifications.lowDiskThresholdBytes = bytes }
                        }
                    }
                    SettingsHairline()
                    AlertRow(symbol: "memorychip", tint: Palette.warning, title: "Low memory",
                             detail: "When memory pressure turns critical, or stays elevated for two minutes.",
                             isOn: binding(\.lowMemory)) { EmptyView() }
                    SettingsHairline()
                    AlertRow(symbol: "externaldrive", tint: CompanionTint.drives, title: "Drive connected",
                             detail: "When an external drive is plugged in.", isOn: binding(\.driveConnected)) { EmptyView() }
                }
            }
        }
        .task { await model.companion?.notifications.refreshAuthorization() }
    }

    private func binding(_ keyPath: WritableKeyPath<NotificationSettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.settings.notifications[keyPath: keyPath] },
                set: { model.companion?.setNotification(keyPath, $0) })
    }

    private func gigabytes(_ values: [Int64]) -> [Int64] { values.map { $0 * 1_000_000_000 } }
}

/// Whether macOS lets Housekeeper show notifications.
private struct PermissionRow: View {
    let poster: NotificationPoster
    let anyOn: Bool

    var body: some View {
        switch poster.authorization {
        case .denied:
            HStack(spacing: 10) {
                Image(systemName: "bell.slash").foregroundStyle(Palette.warning).accessibilityHidden(true)
                Text("macOS has notifications turned off for HouseKeeper.").font(TypeScale.body)
                Spacer()
                Button("Open System Settings") { poster.openSystemSettings() }.buttonStyle(SecondaryButtonStyle())
            }
        case .unavailable:
            Label("Notifications need the HouseKeeper app bundle (not available in a development build).",
                  systemImage: "bell.slash")
                .font(TypeScale.body).foregroundStyle(Palette.secondary)
        case .allowed:
            Label("Allowed in System Settings", systemImage: "checkmark.circle")
                .font(TypeScale.body).foregroundStyle(Palette.mint)
        case .notDetermined where anyOn:
            HStack(spacing: 10) {
                Image(systemName: "bell.badge").foregroundStyle(Palette.amber).accessibilityHidden(true)
                Text("macOS hasn't been asked to show HouseKeeper's notifications yet.").font(TypeScale.body)
                Spacer()
                Button("Allow…") { Task { await poster.requestIfNeeded() } }.buttonStyle(SecondaryButtonStyle())
            }
        case .notDetermined, .unknown:
            Label("macOS asks for permission the first time you turn one on.", systemImage: "bell")
                .font(TypeScale.body).foregroundStyle(Palette.secondary)
        }
    }
}

/// Icon, title and explanation on the left; threshold and switch on the right.
private struct AlertRow<Accessory: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    @Binding var isOn: Bool
    @ViewBuilder let accessory: () -> Accessory
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(TypeScale.bodyStrong)
                .foregroundStyle(isOn ? tint : Palette.tertiary)
                .symbolEffect(.bounce, value: reduceMotion ? false : isOn)
                .frame(width: 30, height: 30)
                .background(Circle().fill((isOn ? tint : Palette.cream).opacity(isOn ? 0.18 : 0.06)))
                .accessibilityHidden(true)
            SettingsLabel(title: title, detail: detail)
            Spacer(minLength: 12)
            accessory()
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch)
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: isOn)
    }
}

struct ThresholdPicker<Value: Hashable>: View {
    let label: String
    let value: Value
    let options: [Value]
    let text: (Value) -> String
    let isEnabled: Bool
    let onChange: (Value) -> Void

    /// "every 7 days", "over 2 GB": the label in front of each choice, as a glass capsule (M24, `ChoiceMenu`).
    var body: some View {
        ChoiceMenu(label: label, value: value, options: options, text: { "\(label.lowercased()) \(text($0))" },
                   isEnabled: isEnabled, onChange: onChange)
    }
}

/// Settings › Menu: the menu-bar icon and which rows its popover shows.
struct MenuSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let menu = model.settings.menuBar
        SettingsPages(pages: ["Visibility", "System", "Hardware", "Actions & drives"]) { page in
            if page == "Visibility" {
                SettingsCard("Menu bar") {
                    MenuRow(symbol: "house.and.flag", tint: Palette.amber, title: "Show HouseKeeper in the menu bar",
                            detail: "Disk, memory, quick actions, network, the \(TrashWording.name), drives and Smart Care, one click away. Live figures update only while its window is open.",
                            isOn: binding(\.showMenuBarExtra))
                }
                SettingsCard("Dock") {
                    MenuRow(symbol: "dock.rectangle", tint: Palette.secondary, title: "Show HouseKeeper in the Dock",
                            detail: dockDetail(menu), isOn: Binding(
                                get: { model.settings.showDockIcon },
                                set: { value in model.updateSettings { $0.showDockIcon = value } }))
                }
            } else {
                SettingsCard("In the menu") {
                    switch page {
                    case "System":
                        MenuRow(symbol: "internaldrive", tint: CompanionTint.disk, title: "Free disk space",
                                detail: "With Clean: safe junk to the \(TrashWording.name) after you confirm, with Undo.",
                                isOn: binding(\.showFreeSpace))
                        SettingsHairline()
                        MenuRow(symbol: "memorychip", tint: Palette.mint, title: "Memory",
                                detail: "Pressure, what's in use, and the apps using the most, each with Quit.",
                                isOn: binding(\.showMemory))
                        SettingsHairline()
                        MenuRow(symbol: "cpu", tint: CompanionTint.cpu, title: "CPU",
                                detail: "Load per core, load average and the apps using the most CPU.", isOn: binding(\.showCPU))
                        SettingsHairline()
                        MenuRow(symbol: "square.stack.3d.forward.dottedline", tint: CompanionTint.gpu, title: "GPU",
                                detail: "Graphics load and the memory the GPU is using.", isOn: binding(\.showGPU))
                    case "Hardware":
                        MenuRow(symbol: "thermometer.medium", tint: CompanionTint.heat, title: "Temperatures and fans",
                                detail: "CPU, GPU and battery in °C, fan speeds and thermal pressure.", isOn: binding(\.showTemperatures))
                        SettingsHairline()
                        MenuRow(symbol: "battery.75percent", tint: CompanionTint.battery, title: "Battery",
                                detail: "Charge, power in or out, time left and cycle count (laptops).", isOn: binding(\.showBattery))
                    default:
                        MenuRow(symbol: "bolt", tint: Palette.amber, title: "Quick actions",
                                detail: "Free Up RAM, Quit Idle Apps and Flush DNS. Each asks before it runs.",
                                isOn: binding(\.showQuickActions))
                        SettingsHairline()
                        MenuRow(symbol: "network", tint: CompanionTint.download, title: "Network",
                                detail: "Download and upload speed of the active connection.",
                                isOn: binding(\.showNetwork))
                        SettingsHairline()
                        MenuRow(symbol: "trash", tint: Palette.mint, title: "\(TrashWording.name) size", detail: nil, isOn: binding(\.showTrash))
                        SettingsHairline()
                        MenuRow(symbol: "externaldrive", tint: CompanionTint.drives, title: "External drives",
                                detail: "With an Eject button for each drive.", isOn: binding(\.showDrives))
                    }
                }
                .disabled(!menu.showMenuBarExtra)
            }
        }
    }

    private func dockDetail(_ menu: MenuBarSettings) -> String {
        if !model.settings.showDockIcon && !menu.showMenuBarExtra {
            return "The Dock icon stays while the menu-bar icon is off, so HouseKeeper is always reachable."
        }
        return "Hidden only while the menu-bar icon is shown, so HouseKeeper is always reachable."
    }

    private func binding(_ keyPath: WritableKeyPath<MenuBarSettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.settings.menuBar[keyPath: keyPath] },
                set: { value in model.updateSettings { $0.menuBar[keyPath: keyPath] = value } })
    }
}

private struct MenuRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String?
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        AlertRow(symbol: symbol, tint: isEnabled ? tint : Palette.tertiary, title: title, detail: detail ?? "",
                 isOn: $isOn) { EmptyView() }
    }
}
