import AppKit
import HousekeepingCore
import SwiftUI

/// Settings › Pro. Housekeeper Free never activates, stores or sends a licence key: Pro is a separate app that owns
/// the licence. This tab lets someone buy Pro, then hands a pasted key to the Pro app (or points to its download).
struct ProSettingsSection: View {
    @State private var showingComparison = false
    @State private var keyInput = ""
    @State private var proApp: URL? = ProSettingsSection.installedProApp()
    @State private var notice: Notice?

    private let purchaseURL = ProPurchaseLink.from(infoDictionary: Bundle.main.infoDictionary)
    private let downloadURL = ProDownloadLink.from(infoDictionary: Bundle.main.infoDictionary)

    private struct Notice: Equatable {
        let text: String
        let isProblem: Bool
    }

    var body: some View {
        VStack(spacing: Metrics.card) {
            statusCard
            licenceCard
            manageCard
        }
        .sheet(isPresented: $showingComparison) { ProComparisonView() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            proApp = Self.installedProApp()
        }
    }

    // MARK: Status and purchase

    private var statusCard: some View {
        SettingsCard("HouseKeeper Pro", footer: "Your Free app stays free. Pro adds storage history, scheduled clean-ups and alerts. Nothing in Free moves behind Pro.") {
            SettingsRow("This app", detail: "HouseKeeper Free. It does not hold a licence.") {
                Text("Free").font(TypeScale.bodyStrong).foregroundStyle(Palette.secondary)
            }
            SettingsHairline()
            SettingsRow("Pro app on this Mac", detail: proApp == nil
                        ? "Not found. Install it after buying, then enter your licence below."
                        : "Found. Enter your licence below to continue there.") {
                Text(proApp.map { FileManager.default.displayName(atPath: $0.path) } ?? "Not installed")
                    .font(TypeScale.body).foregroundStyle(Palette.secondary)
            }
            SettingsHairline()
            SettingsRow("Compare Free and Pro", detail: purchaseURL == nil
                        ? "New purchases from this app are not open yet."
                        : "Opens the Pro page in your browser. You choose whether to buy.") {
                HStack(spacing: Metrics.compact) {
                    Button("Compare") { showingComparison = true }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("settings.pro.compare")
                    if let purchaseURL {
                        Link(destination: purchaseURL) { Label("Get HouseKeeper Pro", systemImage: "arrow.up.forward.app") }
                            .buttonStyle(PrimaryButtonStyle())
                            .accessibilityHint("Opens the HouseKeeper website in your browser")
                            .accessibilityIdentifier("settings.pro.get")
                    }
                }
            }
        }
    }

    // MARK: Licence hand-off

    private var licenceCard: some View {
        SettingsCard("Licence", footer: "Housekeeper Free only checks that the key looks right. It is not sent anywhere or saved. The Pro app activates it and keeps it in your Keychain.") {
            VStack(alignment: .leading, spacing: Metrics.compact) {
                Text("Already bought Pro?").font(TypeScale.bodyStrong)
                Text("Paste the licence key from your receipt or email. Housekeeper Free passes it to the Pro app; you press Unlock Pro there to finish.")
                    .font(TypeScale.caption).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Metrics.compact) {
                    TextField("HK-PRO-PAID-…", text: $keyInput)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                        .onSubmit(continueToPro)
                        .accessibilityLabel("Licence key")
                        .accessibilityIdentifier("settings.pro.key")
                    Button(proApp == nil ? "Continue" : "Continue in Pro", action: continueToPro)
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!ProHandoff.isLicenceKey(keyInput))
                        .accessibilityIdentifier("settings.pro.continue")
                }
                if !keyInput.isEmpty && !ProHandoff.isLicenceKey(keyInput) {
                    Text("That doesn't look like a Pro licence key. It starts with HK-PRO-PAID- or HK-PRO-GIFT-.")
                        .font(TypeScale.caption).foregroundStyle(Palette.secondary)
                }
                if let notice {
                    Label(notice.text, systemImage: notice.isProblem ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(TypeScale.caption)
                        .foregroundStyle(notice.isProblem ? Palette.warning : Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func continueToPro() {
        proApp = Self.installedProApp()
        switch ProHandoff.plan(key: keyInput, proInstalled: proApp != nil, downloadURL: downloadURL) {
        case .invalidKey:
            notice = Notice(text: "Enter a licence key that starts with HK-PRO-PAID- or HK-PRO-GIFT-.", isProblem: true)
        case .openPro(let link):
            NSWorkspace.shared.open(link)
            keyInput = ""
            notice = Notice(text: "Opened HouseKeeper Pro. Press Unlock Pro there to finish. Nothing was activated from here.", isProblem: false)
        case .download(let url):
            NSWorkspace.shared.open(url)
            notice = Notice(text: "Pro isn't installed on this Mac. The download page opened in your browser. After installing, come back and press Continue in Pro.", isProblem: false)
        case .unavailable:
            notice = Notice(text: "Pro isn't installed and its download isn't published here yet. Use the installer link in your licence email, then come back and press Continue.", isProblem: true)
        }
    }

    // MARK: Manage

    private var manageCard: some View {
        SettingsCard("Manage", footer: "Deactivating a Mac, invoices and billing live in the Pro app, where the licence is stored, so they always match what Pro sees.") {
            SettingsRow("Open HouseKeeper Pro", detail: "Activate, deactivate or review your licence and billing in Pro → Settings.") {
                Button("Open Pro") {
                    guard let proApp else { return }
                    NSWorkspace.shared.openApplication(at: proApp, configuration: NSWorkspace.OpenConfiguration())
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(proApp == nil)
                .accessibilityIdentifier("settings.pro.open")
            }
            SettingsHairline()
            SettingsRow("Need help?", detail: "Can't find your key or install Pro? Write to support.") {
                Link(destination: ProComparisonView.licenceHelp) { Label("Licence support", systemImage: "envelope") }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    /// The app macOS would open for `housekeeper-pro://`. Free does not declare the scheme, so any result is the Pro
    /// app. A link carries no key here.
    private static func installedProApp() -> URL? {
        NSWorkspace.shared.urlForApplication(toOpen: ProHandoff.probeURL)
    }
}
