import AppKit
import HousekeepingCore
import SwiftUI

/// Saved Wi-Fi networks, open ones first; Remove (an administrator command, on click) sits in the heading.
struct WiFiCard: View {
    @Bindable var model: ProtectionModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let wifi = model.report?.wifi ?? WiFiReport()
        let count = model.selectedWiFi.count
        M5SectionCard(id: ProtectionModel.Section.wifi.rawValue, title: "Wi-Fi Networks", detail: detail(wifi),
                      note: "Networks this Mac joins automatically. Open ones aren't encrypted.",
                      badge: wifi.open.isEmpty ? nil : ("exclamationmark.triangle.fill", Palette.warning, "open networks saved")) {
            Button { model.requestWiFiRemoval() } label: {
                if model.working.contains(.wifi) {
                    WorkingLabel("Forgetting…")
                } else {
                    Text(count == 0 ? "Remove…" : "Remove \(count == 1 ? "1 network" : "\(count) networks")…")
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(count == 0 || wifi.device == nil || model.isWorking)
            .help("Asks for an administrator password")
            .accessibilityHint(count == 0 ? "Select networks first" : "Shows the exact command and asks first")
        } content: {
            if let note = wifi.note {
                Banner(symbol: "info.circle", text: note, tint: Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let outcome = model.wifiOutcome {
                PaneResultBanner(symbol: outcome.isSuccess ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                                 tint: outcome.isSuccess ? Palette.mint : Palette.warning,
                                 text: outcome.isSuccess ? (outcome.message.isEmpty ? "Removed." : outcome.message) : outcome.message,
                                 failure: outcome.isFailure ? model.stepFailures[.wifi] : nil,
                                 dismiss: { model.wifiOutcome = nil })
            }
            if wifi.networks.isEmpty {
                M5EmptyState(symbol: "wifi", tint: IconTile.neutral, title: "No saved networks", count: "0 networks",
                             message: wifi.device == nil ? "No Wi-Fi interface was found on this Mac, so there's no list to read."
                                                         : "This Mac doesn't remember any Wi-Fi networks.")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    group("Open networks", networks: wifi.open, tint: Palette.warning)
                    group("Secure networks", networks: wifi.secure, tint: Palette.mint)
                        .padding(.top, 10)
                }
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: model.wifiOutcome)
        .animation(reduceMotion ? nil : Motion.snappy, value: model.working)
        .sheet(item: Binding(get: { model.pendingWiFi.map(NetworksBox.init) }, set: { if $0 == nil { model.pendingWiFi = nil } })) { box in
            SystemStepConfirmSheet(
                title: box.networks.count == 1 ? "Forget \(box.networks[0].ssid)?" : "Forget \(box.networks.count) networks?",
                message: "Your Mac stops joining \(box.networks.count == 1 ? "it" : "them") automatically. You can join again any time with the password.",
                steps: model.wifiRemovalStep.map { [$0] } ?? [], confirmTitle: "Forget",
                throughHelper: model.changer.runsThroughHelper, // M8
                onConfirm: { model.confirmWiFiRemoval(UserConfirmation()) }, onCancel: { model.pendingWiFi = nil })
        }
    }

    private func detail(_ wifi: WiFiReport) -> String {
        wifi.networks.isEmpty ? "None saved" : "\(wifi.networks.count) saved · \(wifi.open.count) open"
    }

    /// One group per kind of security, with a count badge in its colour.
    private func group(_ title: String, networks: [WiFiNetwork], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) { groupContent(title, networks: networks, tint: tint) }
    }

    @ViewBuilder private func groupContent(_ title: String, networks: [WiFiNetwork], tint: Color) -> some View {
        HStack(spacing: 6) {
            SectionCaption(title)
            Badge(text: "\(networks.count)", tint: tint)
        }
        .padding(.leading, 10)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(networks.count == 1 ? "1 network" : "\(networks.count) networks")
        .accessibilityAddTraits(.isHeader)
        if networks.isEmpty {
            Text("None saved").font(TypeScale.body).foregroundStyle(Palette.tertiary).padding(.horizontal, 10).padding(.bottom, 6)
        }
        ForEach(networks) { network in
            let selected = model.selectedWiFi.contains(network.ssid)
            ListRow(title: network.ssid, subtitle: network.security.label,
                    icon: .tile(network.security.isOpen ? "wifi.exclamationmark" : "wifi",
                                network.security.isOpen ? Palette.warning : ModuleStyle.of(.protection).accent),
                    iconSize: 26) {
                SelectBox(checked: selected, enabled: true, label: network.ssid) { model.toggle(network) }
            } trailing: {
                EmptyView()
            }
            .onTapGesture { model.toggle(network) }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isToggle) // clicking toggles; VoiceOver gets the same default action (M22 VO-4)
            .accessibilityAction { model.toggle(network) }
            .accessibilityLabel(network.ssid)
            .accessibilityValue("\(network.security.label), \(selected ? "selected" : "not selected")")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityActions {
                Button(selected ? "Deselect" : "Select") { model.toggle(network) }
            }
        }
    }
}

private struct NetworksBox: Identifiable {
    let networks: [WiFiNetwork]
    var id: String { networks.map(\.ssid).joined(separator: "|") }
}

/// Apps holding privacy permissions, one heading per app and a row per permission. Revoke (`tccutil reset`, on
/// click) appears under the pointer and is always in the "…" menu, the context menu and the VoiceOver actions.
struct PermissionsCard: View {
    @Bindable var model: ProtectionModel

    var body: some View {
        let report = model.report?.permissions ?? PermissionsReport()
        M5SectionCard(id: ProtectionModel.Section.permissions.rawValue, title: "App Permissions",
                      detail: model.report == nil ? nil : "\(report.apps.count) apps",
                      note: "Apps allowed to see your screen, control your Mac or read protected files.",
                      badge: report.needsFullDiskAccess ? ("lock.shield", Palette.warning, "needs Full Disk Access") : nil) {
            Button("Privacy Settings") { model.openPrivacySettings("Privacy") }
                .buttonStyle(SecondaryButtonStyle())
                .help("Open Privacy & Security in System Settings")
        } content: {
            if case .failed(let message) = report.system {
                Banner(symbol: "exclamationmark.triangle", text: "System permissions couldn't be read: \(message)", tint: Palette.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if report.apps.isEmpty && report.needsFullDiskAccess {
                M5FullDiskAccessState(message: "macOS keeps the permission lists private. Allow HouseKeeper under Full Disk Access, then check again.")
            } else if report.apps.isEmpty {
                M5EmptyState(symbol: "checkmark.seal", tint: Palette.mint, title: "No sensitive permissions", count: "0 apps",
                             message: "No app holds a privacy permission right now.")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(report.apps.enumerated()), id: \.element.id) { index, app in
                        AppPermissionSection(model: model, app: app).padding(.top, index == 0 ? 0 : 10)
                    }
                }
            }
        }
        .sheet(item: $model.pendingRevoke) { grant in
            SystemStepConfirmSheet(
                title: "Revoke \(grant.info.name) for \(grant.client)?",
                message: "The app loses this permission now. If it needs it again, macOS asks you the next time.",
                steps: TCCReader.revokeStep(grant).map { [$0] } ?? [], confirmTitle: "Revoke",
                onConfirm: { model.confirmRevoke(UserConfirmation()) }, onCancel: { model.pendingRevoke = nil })
        }
    }
}

private struct AppPermissionSection: View {
    let model: ProtectionModel
    let app: AppPermissions

    /// Apps outside the scanned folders (e.g. in /System) are named by Launch Services.
    private var displayName: String {
        guard app.name == app.client, !app.clientIsPath else { return app.name }
        return Self.appName(app.client)
    }

    /// An app's name from its bundle ID, or the ID when Launch Services doesn't know it.
    static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            M5GroupHeader(icon: .app(bundleID: app.clientIsPath ? nil : app.client,
                                     fallback: app.clientIsPath ? "terminal" : "app.dashed"),
                          title: displayName, detail: app.clientIsPath ? app.client : nil, // the ID is in the tooltip (M22 P2-9)
                          count: app.grants.count > 1 ? "\(app.grants.count)" : nil)
                .help(app.client)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            ForEach(app.grants) { grant in GrantRow(model: model, grant: grant) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(displayName)
    }
}

private struct GrantRow: View {
    let model: ProtectionModel
    let grant: PermissionGrant
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ListRow(title: grant.info.name, subtitle: subtitle,
                icon: .tile(grant.info.symbol, ModuleStyle.of(.protection).accent), iconSize: 26) {
            EmptyView()
        } trailing: {
            HStack(spacing: 6) {
                Group {
                    if model.working.contains(.revoke(grant.id)) {
                        WorkingLabel("Revoking…")
                    } else if let outcome = model.revokeOutcomes[grant.id] {
                        StepOutcomeLabel(outcome: outcome).transition(.scale(scale: 0.85).combined(with: .opacity))
                    } else if let blocker = TCCReader.revokeBlocker(grant) {
                        Button("Settings") { model.openPrivacySettings(grant.info.anchor) }
                            .buttonStyle(SecondaryButtonStyle())
                            .help(blocker)
                            .opacity(hovering ? 1 : 0)
                            .allowsHitTesting(hovering)
                    } else {
                        Button("Revoke…") { model.pendingRevoke = grant }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(model.isWorking)
                            .opacity(hovering ? 1 : 0)
                            .allowsHitTesting(hovering)
                    }
                }
                .animation(reduceMotion ? nil : Motion.spring, value: model.revokeOutcomes[grant.id])
                .animation(reduceMotion ? nil : Motion.snappy, value: model.working)
                Menu { menuItems } label: {
                    Image(systemName: "ellipsis.circle").font(TypeScale.lead)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 30)
                .help("More actions")
            }
        }
        .shake(on: model.stepFailures[.revoke(grant.id)] ?? 0) // once per failed revoke (M25)
        .onHover { inside in Motion.perform(reduceMotion, Motion.quick) { hovering = inside } }
        .contextMenu { menuItems }
        // One element per permission; Revoke and Settings become actions.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(grant.info.name)
        .accessibilityValue(accessibilityValue)
        .accessibilityActions { menuItems }
    }

    /// When it was allowed, what it controls (Automation) and whether it's limited.
    private var subtitle: String {
        [grant.lastModified.map { "Allowed " + $0.formatted(date: .abbreviated, time: .omitted) },
         grant.indirectObject.map { "controls \(AppPermissionSection.appName($0))" },
         grant.authValue == 3 ? "Limited" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private var accessibilityValue: String {
        var parts = [subtitle]
        if let outcome = model.revokeOutcomes[grant.id] { parts.append(outcome.shortLabel) }
        if let blocker = TCCReader.revokeBlocker(grant) { parts.append(blocker) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    @ViewBuilder private var menuItems: some View {
        if model.revokeOutcomes[grant.id] == nil, TCCReader.revokeBlocker(grant) == nil {
            Button("Revoke \(grant.info.name)…") { model.pendingRevoke = grant }.disabled(model.isWorking)
        }
        Button("Open in Privacy Settings") { model.openPrivacySettings(grant.info.anchor) }
    }
}
