import HousekeepingCore
import SwiftUI

/// The confirmation's pre-flight (M14): while it checks, a quiet placeholder; then, when apps or files need the helper
/// and it isn't connected, "Needs the helper" with the one action that fits its state (Install, Repair, Login Items,
/// Check Again), and what can't be moved at all. Nothing here acts without a click, and Install/Repair confirm first.
struct UninstallPreflightCard: View {
    let model: UninstallerModel
    let helper: HelperModel?
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @State private var confirmInstall = false
    @State private var confirmRepair = false
    /// Goes up once per check that finds apps or files waiting for the helper: the card shakes once (M25).
    @State private var helperFailures = 0

    /// False when the pre-flight found nothing worth saying (everything moves as you): the sheet leaves the card out.
    static func hasContent(_ check: UninstallPreflight?) -> Bool {
        guard let check else { return true }
        return !check.waitingForHelper.isEmpty || !check.filesWaitingForHelper.isEmpty || !check.blocked.isEmpty
            || check.helper == .ready
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.control) {
            if let check = model.preflight {
                if !check.waitingForHelper.isEmpty || !check.filesWaitingForHelper.isEmpty {
                    needsHelper(check).shake(on: helperFailures).transition(.blurFade)
                }
                if !check.blocked.isEmpty {
                    note("\(names(check.blocked)) can't be moved: \(check.blocked[0].blockedReason ?? "")",
                         symbol: "nosign", tint: Palette.warning)
                }
                if check.helper == .ready {
                    note("Items owned by the system go through Housekeeper's helper. Undo puts them back too.",
                         symbol: "checkmark.shield", tint: Palette.mint)
                }
            } else {
                HStack(spacing: Metrics.control) {
                    WorkingSpinner()
                    Text("Checking which items your account can move…").font(TypeScale.body).foregroundStyle(Palette.secondary)
                }
                .accessibilityElement(children: .combine)
                .transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: model.preflight == nil)
        .onChange(of: waitingForHelper) { _, count in if count > 0 { helperFailures += 1 } }
        .onChange(of: helper?.status) { _, status in
            // Installed, approved or repaired from here: check again, so the apps that waited can go too.
            if status == .connected, model.preflight?.helper != .ready, model.preflight?.helper != .notNeeded { model.runPreflight() }
        }
        .confirmationDialog("Install the administrator helper?", isPresented: $confirmInstall) {
            Button("Install") { helper?.install() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("macOS then asks you to allow it in System Settings › Login Items. It only does the tasks listed in Settings › General, only when you click, and only for you.")
        }
        .confirmationDialog("Repair the administrator helper?", isPresented: $confirmRepair) {
            Button("Repair") { helper?.repair() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Housekeeper removes the helper, registers it again and checks that it answers. macOS may ask you to allow it again in Login Items.")
        }
    }

    /// Apps and files the pre-flight found waiting for the helper (0 while it checks).
    private var waitingForHelper: Int {
        (model.preflight?.waitingForHelper.count ?? 0) + (model.preflight?.filesWaitingForHelper.count ?? 0)
    }

    private func needsHelper(_ check: UninstallPreflight) -> some View {
        HStack(alignment: .top, spacing: Metrics.inner) {
            IconTile(symbol: "person.badge.key", accent: Palette.warning, size: 32)
            VStack(alignment: .leading, spacing: Metrics.inset) {
                Text("Needs the helper").font(TypeScale.headline).accessibilityAddTraits(.isHeader)
                Text(explanation(check)).font(TypeScale.body).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if case .unavailable(let reason) = check.helper, reason != UninstallPreflight.helperOff {
                    Text(reason).font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions.padding(.top, Metrics.pair)
            }
            Spacer(minLength: 0)
        }
        .padding(Metrics.gap)
        .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.warning.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).strokeBorder(Palette.warning.opacity(0.22)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Needs the helper")
    }

    private func explanation(_ check: UninstallPreflight) -> String {
        let apps = check.waitingForHelper
        let files = check.filesWaitingForHelper.count
        var text = ""
        if !apps.isEmpty {
            let one = apps.count == 1
            text = "\(names(apps)) \(one ? "is" : "are") owned by the system, so your account can't move \(one ? "it" : "them"). Housekeeper's helper can, but it isn't connected, so \(one ? "it stays" : "they stay") installed"
            text += check.startable.isEmpty ? "." : "; the other apps aren't affected."
        }
        if files > 0 {
            text += (text.isEmpty ? "" : " ") + "\(Format.items(files)) owned by the system stay\(files == 1 ? "s" : "") where \(files == 1 ? "it is" : "they are") until the helper is connected."
        }
        return text
    }

    @ViewBuilder private var actions: some View {
#if HOUSEKEEPER_DEV
        if let helper, !helper.isDevelopmentRoot {
            helperActions(helper)
        } else {
            Text("Development copy: the helper is never used while Housekeeper works on a test folder.")
                .font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
#else
        if let helper { helperActions(helper) }
#endif
    }

    /// The one action that fits the helper's state.
    private func helperActions(_ helper: HelperModel) -> some View {
        HStack(spacing: Metrics.compact) {
            if helper.isWorking || helper.status == .checking {
                WorkingSpinner(size: 12)
                Text("Checking the helper…").font(TypeScale.caption).foregroundStyle(Palette.secondary).workingText()
            } else {
                switch helper.status {
                case .notInstalled:
                    Button("Install Helper…") { confirmInstall = true }.buttonStyle(SecondaryButtonStyle())
                case .needsApproval:
                    Button("Open Login Items") { helper.openLoginItems() }.buttonStyle(SecondaryButtonStyle())
                    checkAgain
                case .notResponding, .needsReinstall, .installFailed:
                    Button("Repair Helper…") { confirmRepair = true }.buttonStyle(SecondaryButtonStyle())
                case .connected:
                    checkAgain
                case .unverified, .notInBuild, .unavailable, .checking:
                    Text("This copy of Housekeeper can't use the helper; see Settings › General.")
                        .font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var checkAgain: some View {
        Button("Check Again") {
            Task {
                await helper?.checkNow()
                model.runPreflight()
            }
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    private func names(_ apps: [UninstallPreflight.App]) -> String {
        ListFormatter.localizedString(byJoining: apps.map(\.plan.app.name))
    }

    private func note(_ text: String, symbol: String, tint: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(TypeScale.body)
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
    }
}
