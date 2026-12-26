import HousekeepingCore
import SwiftUI

struct ActingView: View {
    let flow: ModuleFlow

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            StatusDisc(symbol: "trash", tint: Palette.amber)
            Text("Moving to the \(TrashWording.name)…")
                .font(TypeScale.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Metrics.stateTop)
            Text("Each item is checked again, then moved. Undo stays available afterwards.")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
                .padding(.top, Metrics.inset)
            GlassProgressBar(fraction: Double(flow.actDone) / Double(max(flow.actTotal, 1)), step: flow.actDone)
                .frame(maxWidth: 360)
                .padding(.top, Metrics.header)
                .accessibilityLabel("Progress")
                .accessibilityValue("\(flow.actDone) of \(flow.actTotal)")
            RollingCount(total: flow.actTotal) { flow.actDone }
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
                .padding(.top, Metrics.inset)
                .accessibilityHidden(true) // the bar reads it
            Text(flow.actCurrent)
                .font(TypeScale.caption.monospaced())
                .foregroundStyle(Palette.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)
                .padding(.top, Metrics.inner)
            Spacer()
        }
        .padding(.horizontal, Metrics.stateInset)
        .padding(.vertical, Metrics.inner)
        .frame(maxWidth: .infinity)
    }
}

struct SummaryView: View {
    @Environment(AppModel.self) private var model
    let flow: ModuleFlow
    /// Optional feature-specific re-measurement or follow-up shown after a successful move.
    var extra: AnyView? = nil
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            if let undo = flow.undoOutcome {
                undone(undo)
            } else if let outcome = flow.outcome {
                moved(outcome)
            }
            Spacer()
        }
        .padding(Metrics.stateInset)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func moved(_ outcome: TrashOutcome) -> some View {
        let succeeded = !outcome.moved.isEmpty
        if extra != nil {
            // Space Plan's recheck panel arrives after the first layout pass; a fixed ViewThatFits
            // choice made before it appears would clip the fresh measurements.
            ScrollView { receiptDetails(outcome) }
        } else {
            ViewThatFits(in: .vertical) {
                receiptDetails(outcome)
                ScrollView { receiptDetails(outcome) }
            }
        }
        GlassGroup(spacing: Metrics.control) {
            HStack(spacing: Metrics.control) {
                if succeeded {
                    Button { flow.undo() } label: {
                        if flow.undoing { WorkingLabel("Putting back…", tint: Palette.mint) } else { Text("Undo") }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(flow.undoing)
                    .accessibilityHint("Attempts to restore recorded items still available in the \(TrashWording.name)")
                }
                Button("Back to Results") { flow.phase = .results }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(flow.undoing)
                Button("Done") { flow.startOver() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(flow.undoing)
            }
        }
        .padding(.top, Metrics.inner)
        .animation(reduceMotion ? nil : Motion.snappy, value: flow.undoing)
        Button { model.openTrash() } label: {
            Label("Open \(TrashWording.name)", systemImage: "arrow.up.forward.app")
        }
        .buttonStyle(LinkButtonStyle())
        .font(TypeScale.caption.weight(.medium))
        .padding(.top, Metrics.gap)
        .disabled(flow.undoing)
    }

    /// Why the figure above may be bigger than the space you get back.
    private func receiptNote(_ receipt: CleanupReceipt) -> String {
        var parts: [String] = []
        if receipt.notMovedCount > 0 {
            parts.append("\(Format.items(receipt.notMovedCount)) (\(Format.bytes(receipt.notMovedBytes))) of the \(Format.items(receipt.selectedCount)) you selected stayed where they were; see below for why.")
        }
        if receipt.sharedBytes > 0 {
            parts.append("About \(Format.bytes(receipt.sharedBytes)) is shared with clones or other links, so emptying the \(TrashWording.name) should free roughly \(Format.bytes(receipt.estimatedReclaimBytes)).")
        }
        return parts.joined(separator: " ")
    }

    private func receiptDetails(_ outcome: TrashOutcome) -> some View {
        let succeeded = !outcome.moved.isEmpty
        let complete = succeeded && outcome.failures.isEmpty && outcome.persistenceWarning == nil
        return VStack(spacing: 0) {
            IconTile(symbol: complete ? "checkmark" : "exclamationmark", accent: complete ? Palette.mint : Palette.warning, size: 64)
            Group {
                if succeeded {
                    CountingBytes(bytes: outcome.bytesFreed, prefix: "Moved ", suffix: " to the \(TrashWording.name)")
                } else {
                    Text("Nothing was moved")
                }
            }
            .font(TypeScale.display)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, Metrics.stateTop)
            Text(succeeded
                 ? "\(Format.items(outcome.moved.count)). Empty the \(TrashWording.name) in Finder to get the space back, or put everything back with Undo."
                 : ResultWording.nothingMovedDetail(failed: outcome.failures.count))
                .font(TypeScale.subtitle)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 500)
                .padding(.top, Metrics.compact)
            if succeeded { TrashFreeNote().padding(.top, Metrics.control) } // M14D: the new Trash total
            if succeeded, let receipt = flow.receipt, receipt.fellShort {
                Text(receiptNote(receipt))
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .padding(.top, Metrics.gap)
            }
            if let warning = outcome.persistenceWarning {
                Banner(symbol: "exclamationmark.triangle", text: warning, tint: Palette.warning)
                    .padding(.top, Metrics.gap)
            }
            failures(outcome.failures, verb: "moved")
            if let extra {
                extra.padding(.top, Metrics.gap)
            }
        }
    }

    @ViewBuilder private func undone(_ undo: UndoOutcome) -> some View {
        IconTile(symbol: "arrow.uturn.backward", accent: undo.failures.isEmpty ? Palette.mint : Palette.warning, size: 64)
        Text(ResultWording.putBackTitle(restored: undo.restored.count))
            .font(TypeScale.display)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, Metrics.stateTop)
        Text(ResultWording.putBackDetail(restored: undo.restored.count, failed: undo.failures.count))
            .font(TypeScale.subtitle)
            .foregroundStyle(Palette.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 500)
            .padding(.top, Metrics.compact)
        failures(undo.failures, verb: "put back")
        HStack(spacing: Metrics.control) {
            Button("Back to Results") { flow.phase = .results }.buttonStyle(SecondaryButtonStyle())
            Button("Done") { flow.startOver() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
        }
        .padding(.top, Metrics.block)
        if !undo.failures.isEmpty {
            Button { model.openTrash() } label: {
                Label("Open \(TrashWording.name)", systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(LinkButtonStyle())
            .font(TypeScale.caption.weight(.medium))
            .padding(.top, Metrics.gap)
        }
    }

    @ViewBuilder private func failures(_ failures: [TrashFailure], verb: String) -> some View {
        if failures.contains(where: { $0.block == .needsFullDiskAccess }) {
            Button("Open Full Disk Access Settings") { model.openFullDiskAccessSettings() }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, Metrics.gap)
        }
        if failures.contains(where: { $0.block == .needsAdministrator(helperCanHelp: true) }) {
            Button("Turn on helper") { model.showSettings("general") }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, Metrics.compact)
        }
        if !failures.isEmpty {
            FailureDisclosure(failures: failures.map {
                FailureLine(path: $0.path, reason: $0.block.map { "\($0.nextStep): \($0.reason)" } ?? $0.reason)
            }, verb: verb, roots: model.roots)
                .frame(width: 340) // the label lines up under the centred buttons (M22 P2-7)
                .padding(.top, Metrics.gap)
        }
    }
}

/// The Undo button while it works: the spinner and "Putting back…" (M25). The flows report no undo progress, so
/// there is no bar to drain.
struct FailureLine: Identifiable {
    let path: String
    let reason: String
    var id: String { path }
}

/// "3 items couldn't be moved", opened to the paths and reasons. Shakes once after the screen has settled (M25: a
/// failure arrived), then holds still; the amber does the rest under Reduce Motion.
struct FailureDisclosure: View {
    let failures: [FailureLine]
    let verb: String
    let roots: Roots

    var body: some View {
        DisclosureGroup("\(Format.items(failures.count)) couldn't be \(verb)") {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.inset) {
                    ForEach(failures) { failure in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Format.path(failure.path, roots: roots)).font(TypeScale.caption).lineLimit(1).truncationMode(.middle)
                            Text(failure.reason).font(TypeScale.fine).foregroundStyle(Palette.tertiary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 140)
        }
        .foregroundStyle(Palette.warning)
    }
}

/// A large status symbol on a squircle tile that springs in with one soft ring (progress and summary screens).
struct StatusDisc: View {
    let symbol: String
    let tint: Color
    /// Sparks fly out once as the disc appears (success screens, M25).
    var sparks = false
    @State private var shown = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        IconTile(symbol: symbol, accent: tint, size: 88, prominent: true)
            .symbolEffect(.bounce, value: reduceMotion ? false : shown)
            .background {
                SquircleBurst(color: tint, size: 88)
                if sparks { SparkBurst(tint: tint, size: 88) }
            }
            .scaleEffect(shown || reduceMotion ? 1 : 0.6)
            .opacity(shown || reduceMotion ? 1 : 0)
            .onAppear { Motion.perform(reduceMotion, Motion.pop) { shown = true } }
            .accessibilityHidden(true)
    }
}

/// One expanding squircle outline when a status appears.
private struct SquircleBurst: View {
    let color: Color
    let size: CGFloat
    @State private var done = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
            .stroke(color.opacity(0.6), lineWidth: 2)
            .frame(width: size, height: size)
            .scaleEffect(done ? 1.8 : 0.95)
            .opacity(done || reduceMotion ? 0 : 1)
            .onAppear { Motion.perform(reduceMotion, Motion.reveal.delay(0.15)) { done = true } }
            .allowsHitTesting(false)
    }
}

/// Glass track with a liquid gradient fill, specular highlight, and a radiant photon bead at its leading edge.
struct GlassProgressBar: View {
    let fraction: Double
    /// Goes up once per item done: each change sends one light sweep along the fill (M25); at 100 % the fill turns mint.
    var step = 0
    @Environment(\.reduceMotionEffective) private var reduceMotion
    /// One sweep in flight at a time: a run of small files advances `step` faster than a sweep takes, so steps
    /// inside the 0.5 s window coalesce (the band would otherwise strobe across the fill).
    @State private var sweeps = 0
    @State private var sweepUntil = Date.distantPast

    var body: some View {
        GeometryReader { geometry in
            let clampedFraction = min(max(fraction, 0), 1)
            let width = max(14, geometry.size.width * clampedFraction)
            let done = fraction >= 1
            let tint = done ? Palette.mint : Palette.amber

            ZStack(alignment: .leading) {
                // Liquid fill
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.65), tint, Color.white.opacity(0.85)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: width)
                    .overlay {
                        // Top specular glass highlight
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [.white.opacity(0.35), .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    }
                    .overlay {
                        if !reduceMotion {
                            SweepBand(phase: Double(sweeps))
                                .clipShape(Capsule())
                                .animation(Motion.screen, value: sweeps)
                        }
                    }
                    .shadow(color: tint.opacity(0.70), radius: 10)

                // Radiant leading-edge photon head
                if !done && width > 14 {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 6, height: 6)
                        .shadow(color: tint, radius: 4)
                        .offset(x: width - 8)
                }
            }
            .padding(3)
            .animation(reduceMotion ? nil : Motion.screen, value: fraction)
            .animation(reduceMotion ? nil : Motion.screen, value: done)
        }
        .frame(height: 14)
        .glassCapsule()
        .onChange(of: step) { _, _ in
            let now = Date()
            guard !reduceMotion, now >= sweepUntil else { return }
            sweepUntil = now.addingTimeInterval(0.5)
            sweeps += 1
        }
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(fraction * 100)) percent")
    }
}
