import AppKit
import HousekeepingCore
import SwiftUI

/// Settings › Pro. Housekeeper Free never activates, stores or sends a licence key: Pro is a separate app that owns
/// the licence. This tab lets someone buy Pro, then hands a pasted key to the Pro app (or points to its download).
struct ProSettingsSection: View {
    @State private var showingComparison = false
    @State private var handoff = ProHandoffState()
    @State private var proApp: URL?
    @State private var recipient: ProHandoff.Recipient = .none

    private let purchaseURL = ProPurchaseLink.from(infoDictionary: Bundle.main.infoDictionary)
    private let downloadURL = ProDownloadLink.from(infoDictionary: Bundle.main.infoDictionary)

    var body: some View {
        VStack(spacing: Metrics.card) {
            statusCard
            licenceCard
            manageCard
        }
        .sheet(isPresented: $showingComparison) { ProComparisonView() }
        .onAppear(perform: refreshProApp)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshProApp()
        }
    }

    private func refreshProApp() {
        proApp = Self.installedProApp()
        recipient = Self.recipient(for: proApp)
    }

    // MARK: Status and purchase

    private var statusCard: some View {
        SettingsCard("HouseKeeper Pro", footer: "Your Free app stays free. Pro adds storage history, scheduled clean-ups and alerts. Nothing in Free moves behind Pro.") {
            SettingsRow("This app", detail: "HouseKeeper Free. It does not hold a licence.") {
                Text("Free").font(TypeScale.bodyStrong).foregroundStyle(Palette.secondary)
            }
            SettingsHairline()
            SettingsRow("Pro app on this Mac", detail: proAppDetail) {
                Text(proApp.map { FileManager.default.displayName(atPath: $0.path) } ?? "Not installed")
                    .font(TypeScale.body).foregroundStyle(Palette.secondary)
            }
            SettingsHairline()
            SettingsRow("Compare Free and Pro", detail: purchaseURL == nil
                        ? "New purchases from this app are not open yet."
                        : "Opens the Pro page in your browser with current pricing and availability.") {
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

    private var proAppDetail: String {
        switch recipient {
        case .none: "Not found. After buying, install Pro and enter your licence there."
        case .trusted: "Found and signed by the same developer. Enter your licence below to continue there."
        case .untrusted: "An app claims Pro's links, but its signature couldn't be matched to this app's developer. Your key won't be sent to it."
        }
    }

    // MARK: Licence hand-off

    private var licenceCard: some View {
        SettingsCard("Licence", footer: "HouseKeeper Free only checks that the key looks right. It is not sent anywhere or saved. The Pro app activates it and keeps it in your Keychain.") {
            VStack(alignment: .leading, spacing: Metrics.compact) {
                Text("Already bought Pro?").font(TypeScale.bodyStrong)
                Text("Paste the licence key from your receipt or email. HouseKeeper Free passes it to the Pro app; you press Unlock Pro there to finish.")
                    .font(TypeScale.caption).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Metrics.compact) {
                    TextField("HK-PRO-PAID-…", text: $handoff.keyInput)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                        .onSubmit(continueToPro)
                        .accessibilityLabel("Licence key")
                        .accessibilityIdentifier("settings.pro.key")
                    Button(recipient == .trusted ? "Continue in Pro" : "Continue", action: continueToPro)
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!ProHandoff.isLicenceKey(handoff.keyInput))
                        .accessibilityIdentifier("settings.pro.continue")
                }
                if !handoff.keyInput.isEmpty && !ProHandoff.isLicenceKey(handoff.keyInput) {
                    Text("That doesn't look like a Pro licence key. It starts with HK-PRO-PAID- or HK-PRO-GIFT-.")
                        .font(TypeScale.caption).foregroundStyle(Palette.secondary)
                }
                if let notice = handoff.notice {
                    Label(notice.text, systemImage: notice.isProblem ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(TypeScale.caption)
                        .foregroundStyle(notice.isProblem ? Palette.warning : Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func continueToPro() {
        refreshProApp()
        switch ProHandoff.plan(key: handoff.keyInput, recipient: recipient, downloadURL: downloadURL) {
        case .invalidKey:
            handoff.notice = .init(text: "Enter a licence key that starts with HK-PRO-PAID- or HK-PRO-GIFT-.", isProblem: true)
        case .openPro(let link):
            guard let proApp else { return }
            // Open the link with the app whose signature was just checked, so LaunchServices can't hand it to another.
            let state = handoff
            NSWorkspace.shared.open([link], withApplicationAt: proApp, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                let opened = error == nil
                Task { @MainActor in state.finishOpeningPro(opened: opened) }
            }
        case .untrustedRecipient:
            handoff.notice = .init(text: "Your key wasn't sent: the app that handles Pro links isn't signed by HouseKeeper's developer. Open HouseKeeper Pro yourself and enter the key in its Settings → Pro.", isProblem: true)
        case .download(let url):
            if NSWorkspace.shared.open(url) {
                handoff.notice = .init(text: "Pro isn't installed on this Mac. The download page opened in your browser. After installing, open HouseKeeper Pro and enter your licence in its Settings → Pro.", isProblem: false)
            } else {
                handoff.notice = .init(text: "The download page couldn't be opened. Use the installer link in your licence email.", isProblem: true)
            }
        case .unavailable:
            handoff.notice = .init(text: "Pro isn't installed and its download isn't published here yet. Use the installer link in your licence email, then open HouseKeeper Pro and enter your licence in its Settings → Pro.", isProblem: true)
        }
    }

    // MARK: Manage

    private var manageCard: some View {
        SettingsCard("Manage", footer: "Activate or deactivate a Mac in the Pro app. Stripe handles subscription billing in your browser.") {
            if let purchaseURL {
                SettingsRow("Manage billing", detail: "Open the Pro page and use Your licence & subscription to check your plan, find invoices or manage billing in Stripe.") {
                    Link(destination: purchaseURL) { Label("Manage billing", systemImage: "arrow.up.forward.app") }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("settings.pro.manageBilling")
                }
                SettingsHairline()
            }
            SettingsRow("Open HouseKeeper Pro", detail: "Activate, deactivate or review your licence and billing in Pro → Settings.") {
                Button("Open Pro") {
                    guard recipient == .trusted, let proApp else { return }
                    NSWorkspace.shared.openApplication(at: proApp, configuration: NSWorkspace.OpenConfiguration())
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(recipient != .trusted)
                .accessibilityIdentifier("settings.pro.open")
            }
            SettingsHairline()
            SettingsRow("Need help?", detail: "Can't find your key or install Pro? Write to support.") {
                Link(destination: ProComparisonView.licenceHelp) { Label("Licence support", systemImage: "envelope") }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    /// The app macOS would open for `housekeeper-pro://`. Any app can claim the scheme, so this alone proves nothing;
    /// `recipient(for:)` checks its signature before a key is sent. The probe link carries no key.
    private static func installedProApp() -> URL? {
        NSWorkspace.shared.urlForApplication(toOpen: ProHandoff.probeURL)
    }

    private static func recipient(for app: URL?) -> ProHandoff.Recipient {
        ProHandoff.recipient(handler: app.flatMap { HelperCodeRequirement.identity(ofCodeAt: $0, validate: true) },
                             handlerURL: app,
                             own: HelperCodeRequirement.identityOfRunningCode(),
                             ownURL: Bundle.main.bundleURL)
    }
}

/// The key being typed and the last hand-off result. A class, so the hand-off's completion can update it.
@MainActor @Observable
final class ProHandoffState {
    struct Notice: Equatable {
        let text: String
        let isProblem: Bool
    }

    var keyInput = ""
    var notice: Notice?

    func finishOpeningPro(opened: Bool) {
        if opened {
            keyInput = ""
            notice = Notice(text: "Opened HouseKeeper Pro. Press Unlock Pro there to finish. Nothing was activated from here.", isProblem: false)
        } else {
            notice = Notice(text: "HouseKeeper Pro couldn't be opened. Your key is still here. Try again, or open Pro and enter the key from your licence email.", isProblem: true)
        }
    }
}
