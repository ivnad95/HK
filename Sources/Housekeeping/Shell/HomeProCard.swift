import HousekeepingCore
import SwiftUI

/// An optional Home entry point. Nothing opens until the user chooses to explore.
struct HomeProCard: View {
    let suggestsPro: Bool
    let dismissSuggestion: () -> Void
    @State private var showingComparison = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.compact) {
            HStack(alignment: .top, spacing: Metrics.compact) {
                Image(systemName: "sparkle")
                    .font(TypeScale.headline)
                    .foregroundStyle(Palette.pool)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Metrics.tight) {
                    Text("HouseKeeper Pro")
                        .font(TypeScale.headline)
                        .foregroundStyle(Palette.cream)
                        .accessibilityAddTraits(.isHeader)
                    Text(suggestsPro
                         ? "Your first scan is complete. See what’s growing on your Mac and automate the clean-ups you do over and over."
                         : "See what’s growing, catch changes early and set up clean-ups you can review before they run.")
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Metrics.compact) { actions }
                VStack(alignment: .leading, spacing: Metrics.compact) { actions }
            }
        }
        .padding(Metrics.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Metrics.cardRadius, tint: Palette.pool.opacity(0.10), elevation: .raised)
        .sheet(isPresented: $showingComparison) {
            ProComparisonView()
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Explore HouseKeeper Pro") {
            if suggestsPro { dismissSuggestion() }
            showingComparison = true
        }
        .buttonStyle(SecondaryButtonStyle())
        if suggestsPro {
            Button("Dismiss suggestion", action: dismissSuggestion)
                .buttonStyle(.plain)
                .foregroundStyle(Palette.secondary)
        }
    }
}

struct ProComparisonView: View {
    @Environment(\.dismiss) private var dismiss
    // Checkout stays off until a release sets HKProPurchaseURL (Resources/Info.d/40-pro-link.plist), which happens
    // only once Pro has a verified installer. Until then only the enquiry links show.
    private let purchaseURL = ProPurchaseLink.from(infoDictionary: Bundle.main.infoDictionary)
    static let proEnquiries = URL(string: "mailto:info@hubseo.dev?subject=HouseKeeper%20Pro%20availability")!
    static let licenceHelp = URL(string: "mailto:info@hubseo.dev?subject=HouseKeeper%20Pro%20licence%20help")!

    var body: some View {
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
                    section("Included in Free", "Scan and review clean-up candidates, find duplicates and app leftovers, and inspect storage. You can keep using Free without buying a licence.")
                    Divider()
                    Text("What Pro adds")
                        .font(TypeScale.headline)
                        .accessibilityAddTraits(.isHeader)
                    feature("Time Lens", "chart.xyaxis.line",
                            "See which folders are growing between scans, instead of guessing where the space went.")
                    feature("Automation", "repeat",
                            "Set up a recurring clean-up and preview the changes before it runs. Supported moves can still be undone.")
                    feature("Watchdog", "bell.badge",
                            "Catch new background items, permission changes and unusual storage growth.")
                    Divider()
                    if let purchaseURL {
                        section("Get Pro", "Pro is a separate app with its own licence. The page shows the price and takes you to checkout in your browser. Your licence key and the Pro download arrive by email.")
                        Link(destination: purchaseURL) {
                            Label("Get HouseKeeper Pro", systemImage: "arrow.up.forward.app")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityHint("Opens the HouseKeeper website in your browser")
                    } else {
                        section("Interested in Pro?", "Pro is a separate edition. New purchases from this app are not open while we finish verifying the Pro installer.")
                        Link(destination: Self.proEnquiries) {
                            Label("Ask about Pro availability", systemImage: "envelope")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityHint("Opens your email app with an enquiry you can choose to send")
                    }
                    Divider()
                    section("Already have a licence?", "Enter the licence from your receipt in Settings → Pro in this app. Housekeeper Free passes it to the HouseKeeper Pro app, where you finish unlocking. If you need help finding the key or installing Pro, contact support.")
                    Link(destination: Self.licenceHelp) {
                        Label("Contact licence support", systemImage: "envelope")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(Metrics.section)
        .frame(minWidth: 390, idealWidth: 530, maxWidth: 620, minHeight: 420, idealHeight: 490)
    }

    private func feature(_ title: String, _ symbol: String, _ description: String) -> some View {
        HStack(alignment: .top, spacing: Metrics.compact) {
            Image(systemName: symbol)
                .foregroundStyle(Palette.pool)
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
