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
                         ? "Your first scan is complete. If you want to track changes over time or automate repeat tasks, see what the separate Pro app adds."
                         : "Optional tools for storage history, alerts and recurring maintenance.")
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

private struct ProComparisonView: View {
    @Environment(\.dismiss) private var dismiss
    // Same verified public section provides purchase, activation and subscription management.
    private static let productPage = URL(string: "https://housekeeper-mac.pages.dev/#pro")!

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
                    section("What Pro adds", "Time Lens storage history, Watchdog alerts, preview-first Automation, Space Plan and Waste Map.")
                    Text("Pro is a separate app. See the current plan and price on the official HouseKeeper site before you buy.")
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                    Link(destination: Self.productPage) {
                        Label("View Pro plan and checkout", systemImage: "arrow.up.right")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    Divider()
                    section("Already have a licence?", "Open the separate HouseKeeper Pro app and enter the licence from your receipt in Settings → Pro. Use the website to manage your subscription or find activation help.")
                    Link(destination: Self.productPage) {
                        Label("Licence help and account", systemImage: "arrow.up.right")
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
