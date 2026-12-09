import HousekeepingCore
import SwiftUI

/// Settings › General section for the privileged helper (M8, M14): status from a real status check (Connected / Not
/// responding / Needs reinstall), Install / Repair / Uninstall (click only, each confirmed), and in plain words what it
/// can and can't do.
struct HelperSettingsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let helper = model.helper { HelperSettingsContent(helper: helper) }
    }
}

private struct HelperSettingsContent: View {
    let helper: HelperModel
    /// Counts failed states and problems, so the status shakes once for each (M25).
    @State private var failures = 0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        @Bindable var helper = helper
        SettingsCard("Administrator helper",
                     footer: "When the helper is off, everything works as before: system caches and logs are listed only, and admin tasks ask for your password each time.") {
            VStack(alignment: .leading, spacing: Metrics.compact) {
                HelperStatusRow(helper: helper)
                if let problem = helper.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(TypeScale.caption).foregroundStyle(Palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.blurFade)
                }
#if HOUSEKEEPER_DEV
                if helper.isDevelopmentRoot {
                    Label("Development copy: the helper is never installed or used while HouseKeeper works on a test folder.",
                          systemImage: "hammer")
                        .font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
#endif
            }
            .shake(on: failures)
            .onChange(of: helper.status) { _, status in if status.isFailure { failures += 1 } }
            .onChange(of: helper.problem) { _, problem in if problem != nil { failures += 1 } }
            SettingsHairline()
            HelperAbilities()
#if HOUSEKEEPER_DEV
                .background(ScreenshotReveal(isActive: helper.revealForScreenshot))
#endif
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: helper.status)
        .animation(reduceMotion ? nil : Motion.snappy, value: helper.problem)
        .confirmationDialog("Install the administrator helper?", isPresented: $helper.confirmingInstall) {
            Button("Install") { helper.install() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("macOS then asks you to allow it in System Settings › Login Items. It only does the tasks listed here, only when you click, and only for you.")
        }
        .confirmationDialog("Repair the administrator helper?", isPresented: $helper.confirmingRepair) {
            Button("Repair") { helper.repair() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("HouseKeeper removes the helper and registers it again, then checks that it answers. macOS may ask you to allow it again in Login Items. If it still doesn't answer within 10 seconds, it's removed so macOS stops trying to start it.")
        }
        .confirmationDialog("Uninstall the administrator helper?", isPresented: $helper.confirmingUninstall) {
            Button("Uninstall") { helper.uninstall() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Items it moved stay in your \(TrashWording.name). To put them back with Undo, install it again.")
        }
    }
}

/// Icon, state, what it means, and the buttons that fit the state.
private struct HelperStatusRow: View {
    let helper: HelperModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let look = Look(helper.status, info: helper.info)
        HStack(spacing: 12) {
            Image(systemName: look.symbol)
                .font(TypeScale.bodyStrong)
                .foregroundStyle(look.tint)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .symbolEffect(.bounce, value: reduceMotion ? "" : look.symbol)
                .frame(width: 30, height: 30)
                .background(Circle().fill(look.tint.opacity(0.16)))
                .accessibilityHidden(true)
            SettingsLabel(title: look.title, detail: look.detail, working: helper.status == .checking)
                .contentTransition(.opacity)
                .accessibilityElement(children: .ignore)
            .accessibilityLabel("Administrator helper")
            .accessibilityValue("\(look.title). \(look.detail)")
            Spacer(minLength: 12)
            if helper.isWorking || helper.status == .checking { WorkingSpinner() }
            buttons.buttonStyle(SecondaryButtonStyle())
        }
    }

    @ViewBuilder private var buttons: some View {
        // `buttonStyle` on this group styles every button each state shows.
        switch helper.status {
        case .notInstalled:
            Button("Install…") { helper.confirmingInstall = true }
                .disabled(!helper.canInstall)
                .accessibilityHint("Asks for confirmation, then registers the helper with macOS")
        case .needsApproval:
            Button("Open Login Items") { helper.openLoginItems() }
                .accessibilityHint("Opens System Settings, where you allow the helper")
            Button("Uninstall…") { helper.confirmingUninstall = true }.disabled(!helper.canUninstall)
        case .connected:
            Button("Check Again") { helper.checkAgain() }
                .disabled(!helper.canCheckAgain)
                .accessibilityHint("Asks the helper whether it still answers")
            Button("Uninstall…") { helper.confirmingUninstall = true }.disabled(!helper.canUninstall)
        case .notResponding, .needsReinstall:
            Button("Repair…") { helper.confirmingRepair = true }
                .disabled(!helper.canRepair)
                .accessibilityHint("Asks for confirmation, then removes the helper and registers it again")
            Button("Uninstall…") { helper.confirmingUninstall = true }.disabled(!helper.canUninstall)
        case .installFailed:
            Button("Repair…") { helper.confirmingRepair = true }
                .disabled(!helper.canRepair)
                .accessibilityHint("Asks for confirmation, then registers the helper again and checks that it answers")
        case .unverified:
            Button("Uninstall…") { helper.confirmingUninstall = true }.disabled(!helper.canUninstall)
        case .checking, .notInBuild, .unavailable:
            EmptyView()
        }
    }

    private struct Look {
        let symbol: String
        let tint: Color
        let title: String
        let detail: String

        init(_ status: HelperModel.Status, info: HelperStatusInfo?) {
            switch status {
            case .notInstalled:
                (symbol, tint, title) = ("lock.shield", Palette.secondary, "Not installed")
                detail = "Install it to clean system caches and logs, uninstall apps your account can't move, and run admin tasks without a password prompt each time."
            case .needsApproval:
                (symbol, tint, title) = ("hand.raised", Palette.warning, "Waiting for your approval")
                detail = "Allow HouseKeeper in System Settings › General › Login Items & Extensions, then come back here. HouseKeeper then checks that the helper answers."
            case .checking:
                (symbol, tint, title) = ("antenna.radiowaves.left.and.right", Palette.secondary, "Checking…")
                detail = "Asking the helper whether it answers. This takes at most a few seconds."
            case .connected:
                (symbol, tint, title) = ("checkmark.shield", Palette.mint, "Connected")
                let build = info?.build.map { " (build \($0))" } ?? ""
                detail = "The helper\(build) answers. System caches and logs can be reviewed and moved to the \(TrashWording.name), and admin tasks run without a password prompt. Scan again to include system items in results from before."
            case .notResponding(let reason):
                (symbol, tint, title) = ("exclamationmark.shield", Palette.warning, "Not responding")
                detail = "\(reason) Nothing is sent to it until it answers again; Repair registers it afresh."
            case .needsReinstall(let reason):
                (symbol, tint, title) = ("arrow.triangle.2.circlepath", Palette.warning, "Needs reinstall")
                detail = "\(reason) Repair installs the helper from this copy."
            case .installFailed(let reason):
                (symbol, tint, title) = ("xmark.shield", Palette.warning, "Didn't start")
                detail = "\(reason) HouseKeeper removed it again, so macOS doesn't keep trying to start it. This can happen when an older copy of HouseKeeper is still on this Mac: remove other copies, then Repair."
            case .unverified:
                (symbol, tint, title) = ("exclamationmark.shield", Palette.warning, "Installed, but not trusted")
                detail = "The helper in this copy can't be verified, so HouseKeeper doesn't use it. Uninstall it, then install it again."
            case .notInBuild(let reason):
                (symbol, tint, title) = ("shippingbox", Palette.tertiary, "Not in this copy")
                detail = reason
            case .unavailable(let reason):
                (symbol, tint, title) = ("exclamationmark.triangle", Palette.warning, "Unavailable")
                detail = reason
            }
        }
    }
}

private extension HelperModel.Status {
    /// States that mean something went wrong (the row shakes once when one arrives, M25).
    var isFailure: Bool {
        switch self {
        case .notResponding, .needsReinstall, .installFailed, .unverified, .unavailable: true
        default: false
        }
    }
}

/// What the helper can and can't do, in plain words.
private struct HelperAbilities: View {
    private let can = [
        "Move the system caches and logs you select to your \(TrashWording.name), and put them back with Undo",
        "Move an app your account can't move out of /Applications when you uninstall it",
        "Flush the DNS cache, free up RAM, reindex Spotlight and thin local Time Machine snapshots",
        "Forget installer receipts and saved Wi-Fi networks",
    ]
    private let cannot = [
        "Delete anything: everything goes to your \(TrashWording.name)",
        "Touch /System, /usr, your Keychains, Mail, Messages, iCloud Drive or Photos libraries",
        "Run any other command, or act without your click",
        "Answer any app other than this copy of HouseKeeper",
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            list("It can", items: can, symbol: "checkmark.circle", tint: Palette.mint)
            list("It can't", items: cannot, symbol: "xmark.circle", tint: Palette.secondary)
        }
        .padding(.vertical, 2)
    }

    private func list(_ title: String, items: [String], symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(TypeScale.caption.weight(.semibold)).foregroundStyle(Palette.secondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(items, id: \.self) { item in
                Label {
                    Text(item).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
                }
                .font(TypeScale.caption)
                .foregroundStyle(Palette.cream.opacity(0.85))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}
