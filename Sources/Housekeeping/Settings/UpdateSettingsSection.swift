import HousekeepingCore
import SwiftUI

/// Settings › Updates (M8). Checks for a newer version of Housekeeper on click, or at most daily when switched
/// on. Link out only: "Download" opens the release page in the browser; nothing is downloaded or installed.
struct UpdateSettingsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let updates = model.releaseUpdates { UpdateSettingsContent(updates: updates) }
    }
}

private struct UpdateSettingsContent: View {
    let updates: ReleaseUpdatesModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        SettingsCard("Updates", footer: footer) {
            SettingsRow("Installed version") {
                Text(updates.installed?.display ?? "Development build (no version)")
                    .font(TypeScale.body).foregroundStyle(Palette.secondary)
                    .textSelection(.enabled)
            }
            SettingsHairline()
            UpdateStatusRow(updates: updates)
            releaseCard
            SettingsHairline()
            VStack(alignment: .leading, spacing: Metrics.compact) {
                SettingsToggle("Notify me about Free updates",
                               detail: updates.isConfigured
                                   ? "Checks GitHub up to once a day while the app is open. You choose whether to download."
                                   : "Available in a versioned HouseKeeper Free build.",
                               isOn: Binding(get: { updates.autoCheck }, set: { updates.setAutoCheck($0) }))
                    .disabled(!updates.isConfigured)
#if HOUSEKEEPER_DEV
                    .background(ScreenshotReveal(isActive: updates.screenshotStep != nil))
#endif
                if updates.autoCheck && updates.notificationPermissionDenied {
                    Button("Open macOS notification settings") { updates.openNotificationSettings() }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if let problem = updates.storageError {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(TypeScale.caption).foregroundStyle(Palette.warning)
                }
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: updates.status)
    }

    @ViewBuilder private var releaseCard: some View {
        switch updates.status {
        case .available(let release):
            SettingsHairline()
            ReleaseCardView(release: release, requiredSystem: nil, system: updates.system) { updates.openDownload(release) }
                .transition(.blurFade)
        case .needsNewerSystem(let release, let required):
            SettingsHairline()
            ReleaseCardView(release: release, requiredSystem: required, system: updates.system) {}
                .transition(.blurFade)
        default:
            EmptyView()
        }
    }

    private var footer: String {
        guard let source = updates.feedSource else {
            return "Housekeeper never downloads or installs updates by itself."
        }
        return "Checks use \(source) without an account. Release details open in your browser; HouseKeeper Free never downloads or installs an update automatically."
    }
}

/// Icon, what's known, when it was last checked, and Check Now.
private struct UpdateStatusRow: View {
    let updates: ReleaseUpdatesModel
    /// Counts failed checks, so the row shakes once for each (M25).
    @State private var failures = 0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let look = Look(updates)
        HStack(spacing: 12) {
            Image(systemName: look.symbol)
                .font(TypeScale.bodyStrong)
                .foregroundStyle(look.tint)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .symbolEffect(.bounce, value: reduceMotion ? "" : look.symbol)
                .frame(width: 30, height: 30)
                .background(Circle().fill(look.tint.opacity(0.16)))
                .accessibilityHidden(true)
            SettingsLabel(title: look.title, detail: look.detail, working: updates.isChecking)
                .contentTransition(.opacity)
                .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            if updates.isChecking {
                if reduceMotion {
                    Image(systemName: "hourglass").accessibilityHidden(true)
                } else {
                    WorkingSpinner().accessibilityHidden(true)
                }
            }
            if updates.isConfigured {
                Button("Check for Updates") { updates.checkNow() }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(updates.isChecking || !updates.canCheckNow)
                    .accessibilityHint("Asks the update server for the newest version")
            }
        }
        .shake(on: failures)
        .onChange(of: updates.status) { _, status in
            if case .failed = status { failures += 1 }
        }
    }

    /// Symbol, tint and text for each status.
    private struct Look {
        let symbol: String
        let tint: Color
        let title: String
        let detail: String

        @MainActor init(_ updates: ReleaseUpdatesModel) {
            let checked = Self.lastChecked(updates.lastCheck)
            switch updates.status {
            case .notConfigured:
                (symbol, tint, title) = ("antenna.radiowaves.left.and.right.slash", Palette.tertiary, "Not configured for this build")
                detail = "This copy has no update address, so it never checks. Look for newer versions where you got Housekeeper."
            case .misconfigured(let reason):
                (symbol, tint, title) = ("exclamationmark.triangle", Palette.warning, "Update checks are off")
                detail = reason
            case .idle:
                (symbol, tint, title) = ("arrow.triangle.2.circlepath", Palette.secondary, "Not checked yet")
                detail = checked ?? "Check for Updates looks for a newer Free preview."
            case .checking:
                (symbol, tint, title) = ("arrow.triangle.2.circlepath", Palette.amber,
                                         updates.checkIsAutomatic ? "Checking for updates (daily check)…" : "Checking for updates…")
                detail = updates.feedSource.map { "Asking \($0)." } ?? "Asking the update server."
            case .upToDate(let latest):
                (symbol, tint, title) = ("checkmark.seal", Palette.mint, "Housekeeper is up to date")
                detail = "No newer Free build was found (latest version \(latest))." + (checked.map { " \($0)" } ?? "")
            case .available(let release):
                (symbol, tint, title) = ("arrow.down.circle", Palette.amber, "Version \(release.version), build \(release.build ?? "—") is available")
                detail = checked ?? "Found by the last check."
            case .needsNewerSystem(let release, let required):
                (symbol, tint, title) = ("desktopcomputer.trianglebadge.exclamationmark", Palette.warning,
                                         "Version \(release.version) needs macOS \(required)")
                detail = checked ?? "Found by the last check."
            case .failed(let reason):
                (symbol, tint, title) = ("wifi.exclamationmark", Palette.warning, "Couldn't check for updates")
                detail = reason + (checked.map { " \($0)" } ?? "")
            }
        }

        static func lastChecked(_ date: Date?) -> String? {
            guard let date else { return nil }
            if abs(date.timeIntervalSinceNow) < 60 { return "Last checked just now." }
            return "Last checked \(date.formatted(.relative(presentation: .named)))."
        }
    }
}
