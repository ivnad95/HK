import HousekeepingCore
import SwiftUI

/// Network: download and upload speed from the interface byte counters, each with a live sparkline,
/// and the interface carrying the default route. Read-only.
struct CompanionNetworkCard: View {
    let live: CompanionLiveModel

    var body: some View {
        CompanionCard {
            CompanionCardHeader(symbol: "network", tint: CompanionTint.download, title: "Network", subtitle: subtitle,
                                working: live.interface == nil && !live.interfaceKnown) { // "Checking…" until the first sample
                if live.isLive { LiveBadge(rate: live.rate) }
            }
            HStack(spacing: Metrics.control) {
                RateColumn(symbol: "arrow.down", title: "Download", rate: live.rate?.download, history: live.download,
                           tint: CompanionTint.download)
                RateColumn(symbol: "arrow.up", title: "Upload", rate: live.rate?.upload, history: live.upload,
                           tint: CompanionTint.upload)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var subtitle: String {
        if let interface = live.interface { return interface.label }
        return live.interfaceKnown ? "Not connected" : "Checking…"
    }
}

private struct RateColumn: View {
    let symbol: String
    let title: String
    let rate: Double?
    let history: SampleHistory
    let tint: Color
    @Environment(\.companionOpenCount) private var openCount

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: Metrics.compact) {
                IconTile(symbol: symbol, accent: tint, size: 24)
                VStack(alignment: .leading, spacing: -1) {
                    Text(title).font(TypeScale.caption).foregroundStyle(CompanionInk.muted)
                    RollingRate(bytesPerSecond: rate)
                        .font(TypeScale.panelStat)
                        .foregroundStyle(CompanionInk.primary)
                }
            }
            Sparkline(history: history, tint: tint, minimumCeiling: 64_000)
                .frame(height: 24)
                .id(openCount)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous).fill(Palette.cream.opacity(0.045)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(rate.map { Format.bytes(Int64($0)) + " per second" } ?? "measuring")
    }
}

/// "Live" with a dot that sends out one soft ring when the speed changes materially (only while sampling runs).
/// M26 (P9): before, a ring went out on every sample, which was a new view and a 1.1 s animation every 1.5 s even
/// on an idle network.
struct LiveBadge: View {
    let rate: NetworkRate?
    @State private var pulses = 0
    @State private var pulsed: NetworkRate?
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                if !reduceMotion {
                    PulseRing(color: Palette.mint).id(pulses)
                }
                Circle().fill(Palette.mint).frame(width: 6, height: 6).shadow(color: Palette.mint, radius: 3)
            }
            .frame(width: 10, height: 10)
            Text("Live").font(TypeScale.caption.weight(.semibold)).foregroundStyle(Palette.mint)
        }
        .padding(.horizontal, Metrics.compact)
        .padding(.vertical, 3)
        .background(Capsule().fill(Palette.mint.opacity(0.12)))
        .onChange(of: rate) { _, new in
            guard let new, new.differsMaterially(from: pulsed) else { return }
            pulsed = new
            pulses += 1
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live, updating every \(CompanionLiveModel.intervalSeconds.formatted()) seconds")
    }
}

/// One ring that expands and fades (one per material change of speed).
private struct PulseRing: View {
    let color: Color
    @State private var done = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Circle()
            .stroke(color.opacity(0.7), lineWidth: 1.2)
            .frame(width: 6, height: 6)
            .scaleEffect(done ? 2.6 : 1)
            .opacity(done ? 0 : 0.9)
            .onAppear { Motion.perform(reduceMotion, Motion.reveal) { done = true } }
            .allowsHitTesting(false)
    }
}
