import HousekeepingCore
import SwiftUI

/// One row per part: waiting → scanning (comet) → done ✓ with what it found, or needs access.
struct SmartCareScanningView: View {
    let model: SmartCareModel
    let flow: ModuleFlow
    @State private var confirmStop = false
    @Environment(AppModel.self) private var app

    var body: some View {
        let parts = model.scannedParts
        let done = parts.filter { if case .done = model.state($0) { true } else { false } }.count
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            let active = parts.first { model.state($0) == .scanning }
            VStack(spacing: Metrics.compact) {
                OpticalWaveScanner(
                    symbol: active?.symbol ?? "waveform.path.ecg",
                    tint: active?.accent ?? Palette.peach,
                    progress: Double(done) / Double(max(1, parts.count)),
                    side: 112
                )
                Text(active.map { "Checking " + $0.title } ?? "Scanning your Mac")
                    .font(TypeScale.title)
                    .accessibilityAddTraits(.isHeader)
                ProgressView(value: Double(done), total: Double(max(1, parts.count)))
                    .tint(Palette.freeAction)
                    .accessibilityLabel("Completed checks")
            }
            .padding(Metrics.block)
            .frame(maxWidth: 560)
            .glassSurface(cornerRadius: Metrics.cardRadius)
            // The flow writes the path ten times a second; the label samples it and crossfades, never moves (M25).
            ScanPathLabel(roots: app.roots, read: { flow.currentPath }, maxWidth: 560)
                .padding(.top, Metrics.compact)
            VStack(spacing: Metrics.pair) {
                ForEach(parts, id: \.self) { part in
                    PartProgressRow(part: part, state: model.state(part))
                }
            }
            .padding(Metrics.compact)
            .frame(maxWidth: 560)
            .glassSurface(cornerRadius: Metrics.cardRadius)
            .padding(.top, 22) // tuned
            // Two figures, two badges: each rolls on its own (M25).
            HStack(spacing: Metrics.compact) {
                Badge(text: "\(done) of \(parts.count) done", value: Double(done))
                Sampled({ flow.itemsVisited }) { found in
                    Badge(text: "\(found.formatted()) items checked", value: Double(found))
                }
            }
            .padding(.top, Metrics.gap)
            .accessibilityElement(children: .combine)
            Button("Stop") { confirmStop = true }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Stop scan")
                .padding(.top, Metrics.header)
            Spacer(minLength: 16)
        }
        .padding(.horizontal, Metrics.stateInset)
        .frame(maxWidth: .infinity)
        .confirmationDialog("Stop Smart Care?", isPresented: $confirmStop) {
            Button("Stop Scan", role: .destructive) { flow.stopScan() }
            Button("Keep Scanning", role: .cancel) {}
        } message: {
            Text("Nothing has been changed. You can run Smart Care again any time.")
        }
    }

}

struct PartProgressRow: View {
    let part: SmartCarePart
    let state: SmartCareModel.PartState
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ListRow(title: part.title, subtitle: part.shortDetail, minHeight: 48) {
            icon
        } trailing: {
            trailing
        }
        .background {
            if state == .scanning {
                RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [part.accent.opacity(0.12), Palette.cream.opacity(0.04)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                            .strokeBorder(part.accent.opacity(0.35), lineWidth: 1)
                    )
                    .shadow(color: part.accent.opacity(0.15), radius: 8)
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: state)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(part.title)
        .accessibilityValue(accessibilityValue)
    }

    private var isWaiting: Bool { state == .waiting }

    private var icon: some View {
        IconTile(symbol: part.symbol, accent: part.accent, size: 32)
            .opacity(isWaiting ? 0.45 : 1)

    }

    @ViewBuilder private var trailing: some View {
        switch state {
        case .waiting:
            Text("Waiting").font(TypeScale.body).foregroundStyle(Palette.tertiary)
        case .scanning:
            Text("Scanning…").font(TypeScale.body).foregroundStyle(Palette.cream)
        case .done(let summary):
            HStack(spacing: Metrics.compact) {
                if summary.needsFullDiskAccess {
                    Chip(text: "Needs access", symbol: "lock", tint: Palette.warning)
                }
                if let value = summary.valueText {
                    Text(value)
                        .font(TypeScale.rowDetail)
                        .monospacedDigit()
                        .foregroundStyle(summary.isEmpty ? Palette.secondary : Palette.cream)
                }
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Palette.mint)
                    .symbolEffect(.bounce, value: reduceMotion ? 0 : summary.seconds)
                    .shadow(color: Palette.mint.opacity(0.55), radius: 4)
                    .transition(.scale.combined(with: .opacity))
            }
        }
    }

    private var accessibilityValue: String {
        switch state {
        case .waiting: "Waiting"
        case .scanning: "Scanning"
        case .done(let summary):
            ([summary.valueText] + [summary.needsFullDiskAccess ? "Needs Full Disk Access" : nil]).compactMap { $0 }
                .joined(separator: ", ")
        }
    }
}

extension SmartCarePart {
    /// What the part looks at, under its title.
    var shortDetail: String {
        switch self {
        case .cleanup: "Caches, logs and other junk"
        case .duplicates: "Exact copies in your home folder"
        case .leftovers: "Removed apps and old installers"
        case .privacy: "Browser history and cookies"
        case .startup: "Background items"
        }
    }
}

extension SmartCarePartSummary {
    /// Nothing was found (and nothing was blocked).
    var isEmpty: Bool {
        switch part {
        case .privacy: (privacy?.traces ?? 0) == 0
        case .startup: (startup?.attention ?? 0) == 0
        default: bytes == 0
        }
    }

    /// "1.2 GB", "35 traces", "3 to check"; nil when a blocked part found nothing to show.
    @MainActor var valueText: String? { // `Format.bytes` is main-actor (M26 P16)
        if isEmpty && needsFullDiskAccess { return nil }
        switch part {
        case .privacy:
            let traces = privacy?.traces ?? 0
            return traces == 0 ? "No traces" : traces == 1 ? "1 trace" : "\(traces.formatted()) traces"
        case .startup:
            let count = startup?.attention ?? 0
            return count == 0 ? "All fine" : "\(count) to check"
        default:
            return bytes == 0 ? "Nothing found" : Format.bytes(bytes)
        }
    }
}
