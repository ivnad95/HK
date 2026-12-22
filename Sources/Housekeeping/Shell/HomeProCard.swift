import AppKit
import HousekeepingCore
import SwiftUI

/// The one above-fold Pro entry point on Home. It keeps Scan Mac as the primary task: a concise
/// benefit, one teal-glass "Get HouseKeeper Pro" button and a quieter "Compare plans" link.
/// Nothing opens until someone chooses it.
struct HomeProCard: View {
#if APP_STORE
    var body: some View { EmptyView() }
#else
    @State private var showingComparison = false
    private let purchaseURL = ProPurchaseLink.from(infoDictionary: Bundle.main.infoDictionary)

    var body: some View { content }

    private var content: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Metrics.compact) {
                lead
                Spacer(minLength: Metrics.compact)
                actions
            }
            VStack(alignment: .leading, spacing: Metrics.compact) {
                lead
                actions
            }
        }
        .padding(.horizontal, Metrics.section)
        .padding(.vertical, Metrics.inner)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Metrics.panelRadius, tint: Palette.turquoise.opacity(0.12), elevation: .raised)
        .sheet(isPresented: $showingComparison) { ProComparisonView() }
    }

    private var lead: some View {
        HStack(alignment: .center, spacing: Metrics.compact) {
            Image(systemName: "sparkles")
                .font(TypeScale.headline)
                .foregroundStyle(Palette.turquoise)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("HouseKeeper Pro")
                    .font(TypeScale.bodyStrong)
                    .foregroundStyle(Palette.cream)
                    .accessibilityAddTraits(.isHeader)
                Text("Keep your projects protected and see what filled your Mac since the last scan.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: Metrics.compact) {
            Button("Compare plans") { showingComparison = true }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("home.pro.compare")
            if let purchaseURL {
                ProOpenButton(title: "Get HouseKeeper Pro", url: purchaseURL, kind: .tealGlass,
                              identifier: "home.pro.get",
                              hint: "Opens the official HouseKeeper Pro page on housekeeper-mac.pages.dev in your browser")
            } else {
                ProUnavailableNote(compact: true)
            }
        }
    }
#endif
}

/// Opens a trusted Pro page in the system browser through `ProPurchaseCoordinator`. Rapid clicks
/// open one tab. If macOS refuses the link, Retry and Copy official link appear in place, so the
/// person stays in Free and is never told something opened when it did not.
struct ProOpenButton: View {
    enum Kind { case tealGlass, primary, secondary }

    let title: String
    var systemImage: String = "arrow.up.forward.square"
    let url: URL
    var kind: Kind = .primary
    let identifier: String
    var hint: String = "Opens the official HouseKeeper website in your browser"

    @State private var coordinator = ProPurchaseCoordinator(open: { NSWorkspace.shared.open($0) })
    @State private var copied = false
    @State private var copyReset: Task<Void, Never>?

    var body: some View {
#if APP_STORE
        EmptyView()
#else
        VStack(alignment: .leading, spacing: 6) {
            button
            if case .failed = coordinator.attempt {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Couldn’t open your browser.", systemImage: "exclamationmark.triangle.fill")
                        .font(TypeScale.captionStrong)
                        .foregroundStyle(Palette.warning)
                    HStack(spacing: Metrics.compact) {
                        Button("Retry") { _ = coordinator.retry() }
                            .buttonStyle(LinkButtonStyle(ink: Palette.cream))
                            .accessibilityIdentifier("\(identifier).retry")
                        Button(copied ? "Link copied" : "Copy official link") { copyLink() }
                            .buttonStyle(LinkButtonStyle())
                            .accessibilityIdentifier("\(identifier).copy")
                    }
                    Text("You can also open \(url.host ?? "the HouseKeeper site") in your browser yourself.")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .contain)
            }
        }
        .onDisappear { copyReset?.cancel() }
#endif
    }

    @ViewBuilder private var button: some View {
        switch kind {
        case .tealGlass:
            Button(action: open) { label }
                .buttonStyle(ProTealGlassButtonStyle())
                .accessibilityIdentifier(identifier)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityHint(hint)
        case .primary:
            Button(action: open) { label }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier(identifier)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityHint(hint)
        case .secondary:
            Button(action: open) { label }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier(identifier)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityHint(hint)
        }
    }

    private var label: some View {
        HStack(spacing: Metrics.inset) {
            Text(title)
            Image(systemName: systemImage)
                .font(TypeScale.label.weight(.semibold))
                .accessibilityHidden(true)
        }
    }

    private var accessibilityLabel: String {
        "\(title), opens the HouseKeeper website in your browser"
    }

    private func open() {
        _ = coordinator.open(url)
    }

    private func copyLink() {
        guard let text = ProPurchaseCoordinator.copyText(for: url) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        copyReset?.cancel()
        copyReset = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }
}

/// Teal glass for the single Get HouseKeeper Pro action: dark ink on teal for contrast, a crisp
/// top edge highlight and a steady footprint under the pointer.
struct ProTealGlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TypeScale.bodyStrong)
            .padding(.horizontal, Metrics.section)
            .frame(minHeight: 38)
            .foregroundStyle(isEnabled ? Palette.onAccent : Palette.cream.opacity(0.4))
            .glassCapsule(tint: isEnabled ? Palette.turquoise.opacity(0.94) : nil, interactive: isEnabled)
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.78), Color.white.opacity(0.10)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 1)
            }
            .shadow(color: Palette.turquoise.opacity(configuration.isPressed ? 0.12 : 0.26),
                    radius: configuration.isPressed ? 4 : 10, y: configuration.isPressed ? 1 : 3)
            .pressable(pressed: configuration.isPressed, lift: false)
    }
}

/// Shown instead of a dead purchase button when the build has no valid Pro link. The support
/// address is the same one used for licence help.
struct ProUnavailableNote: View {
    var compact = false

    var body: some View {
#if APP_STORE
        EmptyView()
#else
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.compact) { text; link }
            VStack(alignment: .leading, spacing: 2) { text; link }
        }
        .accessibilityElement(children: .contain)
#endif
    }

    private var text: some View {
        Text(compact ? "Pro purchases are not set up in this build." : "Pro purchases are not set up in this build. Housekeeper Free still works fully.")
            .font(TypeScale.caption)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var link: some View {
        Link("Contact support", destination: ProComparisonView.proEnquiries)
            .font(TypeScale.captionStrong)
            .accessibilityHint("Opens your email app with a Pro enquiry you can choose to send")
    }
}

/// A small, dismissible suggestion shown after the first completed scan. Dismissal is stored in
/// the app's own onboarding state, so repeat scans do not show it again.
struct ProPostScanSuggestion: View {
    @Environment(AppModel.self) private var app
    @State private var showingComparison = false

    var body: some View {
#if APP_STORE
        EmptyView()
#else
        HStack(alignment: .center, spacing: Metrics.compact) {
            Image(systemName: "clock.arrow.circlepath")
                .font(TypeScale.headline)
                .foregroundStyle(Palette.turquoise)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Track how this folder changes over time")
                    .font(TypeScale.bodyStrong)
                    .foregroundStyle(Palette.cream)
                Text("HouseKeeper Pro keeps a history of what grew or shrank between scans.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Metrics.compact)
            Button("See Pro features") {
                app.dismissProDiscovery()
                showingComparison = true
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
            .accessibilityHint("Opens a short comparison of Free and Pro")
            .accessibilityIdentifier("results.pro.suggestion.open")
            Button {
                app.dismissProDiscovery()
            } label: {
                Image(systemName: "xmark")
                    .font(TypeScale.captionStrong)
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss Pro suggestion")
            .accessibilityIdentifier("results.pro.suggestion.dismiss")
        }
        .padding(.horizontal, Metrics.section)
        .padding(.vertical, Metrics.compact)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Metrics.panelRadius, tint: Palette.turquoise.opacity(0.10), elevation: .rest)
        .sheet(isPresented: $showingComparison) { ProComparisonView() }
#endif
    }
}

/// A concise comparison sheet. It names what Free already includes, what Pro adds and that Pro is
/// a separate app. Current pricing and availability live on the official page, so nothing here hard-codes
/// a price. Someone who already bought Pro gets a direct route to Settings › Pro and licence support.
struct ProComparisonView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    // The official Pro page controls current checkout availability.
    private let purchaseURL: URL?
    static let proEnquiries = URL(string: "mailto:info@hubseo.dev?subject=HouseKeeper%20Pro%20availability")!
    static let licenceHelp = URL(string: "mailto:info@hubseo.dev?subject=HouseKeeper%20Pro%20licence%20help")!

    init() {
        purchaseURL = ProPurchaseLink.from(infoDictionary: Bundle.main.infoDictionary)
    }

    var body: some View {
#if APP_STORE
        EmptyView()
#else
        VStack(alignment: .leading, spacing: Metrics.gap) {
            HStack {
                Text("Free or Pro?")
                    .font(TypeScale.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.gap) {
                    section("Included in Free", "Housekeeper Free stays useful on its own. Nothing in Free moves behind Pro.")
                    feature("Scan and review", "magnifyingglass",
                            "See cleanup candidates, duplicates, similar photos and app leftovers before anything moves.")
                    feature("Safe Trash with Undo", "arrow.uturn.backward",
                            "Approved items go to the Trash through one guarded path and can be restored while they are still there.")
                    feature("Storage overview", "chart.pie",
                            "See how folders and files use disk space, and find large or old files.")
                    Divider()
                    Text("What Pro adds")
                        .font(TypeScale.headline)
                        .accessibilityAddTraits(.isHeader)
                    feature("Space Plan", "target",
                            "Set a storage goal and review what can move to reach it, with your projects kept protected.")
                    feature("Developer Workspace", "hammer",
                            "Find generated build folders, offline caches and archives in your projects before clearing them.")
                    feature("Time Lens", "chart.xyaxis.line",
                            "See which folders are growing between scans, instead of guessing where the space went.")
                    feature("Automation", "repeat",
                            "Set up a recurring clean-up and preview the changes before it runs. Supported moves can still be undone.")
                    Divider()
                    if let purchaseURL {
                        section("Get Pro", "HouseKeeper Pro is a separate app with its own installer and licence. Open the official Pro page in your browser to see current pricing and availability; the page, not this app, controls whether sales are open. After purchase, your licence key and installer link arrive by email.")
                        ProOpenButton(title: "Get HouseKeeper Pro", url: purchaseURL, kind: .tealGlass,
                                      identifier: "comparison.pro.get",
                                      hint: "Opens the official HouseKeeper Pro page on housekeeper-mac.pages.dev in your browser")
                    } else {
                        section("Get Pro", "HouseKeeper Pro is a separate app with its own installer and licence. Purchases from this build are not set up.")
                        ProUnavailableNote()
                        Link(destination: Self.proEnquiries) {
                            Label("Ask about Pro availability", systemImage: "envelope")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityHint("Opens your email app with an enquiry you can choose to send")
                    }
                    Divider()
                    section("Already bought Pro?", "Install HouseKeeper Pro from your licence email, then enter your key there in Settings → Pro. You can also paste your key in this app's Settings → Pro to continue in the installed Pro app. Billing, invoices and cancelling a subscription are in Settings → Pro or on the Pro page.")
                    HStack(spacing: Metrics.compact) {
                        Button("Open Settings › Pro") {
                            dismiss()
                            DispatchQueue.main.async { app.showSettings("pro") }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityHint("Shows licence hand-off and billing links")
                        .accessibilityIdentifier("comparison.pro.settings")
                        Link("Contact licence support", destination: Self.licenceHelp)
                            .buttonStyle(SecondaryButtonStyle())
                            .accessibilityHint("Opens your email app with a licence help message you can choose to send")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(Metrics.section)
        .frame(minWidth: 390, idealWidth: 540, maxWidth: 620, minHeight: 440, idealHeight: 520)
#endif
    }

    private func feature(_ title: String, _ symbol: String, _ description: String) -> some View {
        HStack(alignment: .top, spacing: Metrics.compact) {
            Image(systemName: symbol)
                .foregroundStyle(Palette.turquoise)
                .frame(width: 24)
                .accessibilityHidden(true)
            section(title, description)
        }
    }

    private func section(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: Metrics.tight) {
            Text(title).font(TypeScale.bodyStrong).accessibilityAddTraits(.isHeader)
            Text(description)
                .font(TypeScale.body)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
