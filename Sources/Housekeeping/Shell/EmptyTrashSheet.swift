import HousekeepingCore
import SwiftUI

/// M24: the one confirmation before the Trash is emptied, from the sidebar's Trash line. The only irreversible step
/// in Housekeeper, so it says so: size, items, every disk, and which History batches lose their Put Back. Finder
/// does the emptying (`TrashEmptier`); a failure stays in the sheet with the next step and a Try Again.
///
/// Safety: the button arms 600 ms after the sheet appears (a stray click or double-click can't land on it), Return
/// doesn't press it, and under a development root Finder is never asked (the sheet shows why).
struct EmptyTrashSheet: View {
    let trash: TrashStatus
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @State private var working = false
    @State private var failure: String?
    @State private var armed = false
    /// M25: counts failures, so each new one nudges the card once (the same message twice still counts).
    @State private var failures = 0
    static let armDelay: Duration = .milliseconds(600)
    /// History batches with something still in the Trash: their Put Back stops working. Counted once (lstat per entry).
    @State private var batches = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.header) {
            HStack(spacing: Metrics.gap) {
                IconTile(symbol: "trash", accent: Palette.warning, size: 48, prominent: true)
                    .symbolEffect(.pulse, isActive: working && !reduceMotion) // M25: Finder is at work
                    .symbolEffectsRemoved(reduceMotion)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Empty the \(TrashWording.name)?")
                        .font(TypeScale.title)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(Format.bytes(trash.bytes)) · \(Format.items(trash.items))")
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .monospacedDigit()
                }
            }
            .staggeredAppear(0)
            Label("Finder empties the \(TrashWording.name) on every disk. This can't be undone.", systemImage: "exclamationmark.triangle")
                .font(TypeScale.body)
                .foregroundStyle(Palette.warning)
                .fixedSize(horizontal: false, vertical: true)
                .staggeredAppear(1)
            if batches > 0 {
                Label(putBackNote, systemImage: "arrow.uturn.backward.circle")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let failure {
                Label(failure, systemImage: "xmark.octagon")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            HStack(spacing: Metrics.control) {
                if working {
                    WorkingSpinner()
                    // Finder can't be stopped once asked; a big Trash takes a while, so the sheet may be closed.
                    Text("Finder is emptying the \(TrashWording.name). You can close this; the sidebar follows.")
                        .font(TypeScale.caption).foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(failure == nil && !working ? "Cancel" : "Close") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(failure == nil ? "Empty \(TrashWording.name)" : "Try Again") { Haptic.beat(); Task { await empty() } } // M26 D3
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(working || !armed)
            }
            .staggeredAppear(2)
        }
        .shake(on: failures) // M25: one nudge per new failure, then stillness
        .sheetChrome() // M26 D1
        .animation(reduceMotion ? nil : Motion.snappy, value: failure)
        .animation(reduceMotion ? nil : Motion.snappy, value: working)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Confirm Empty \(TrashWording.name)")
        .task {
            let entries = model.trash.ledger.all
            batches = await runBlocking { Set(entries.filter { PathUtils.lstatError($0.trashed) == 0 }.map(\.batch)).count }
            try? await Task.sleep(for: Self.armDelay)
            armed = true
        }
    }

    private var putBackNote: String {
        batches == 1
            ? "One batch in History still has items in the \(TrashWording.name); its Put Back stops working."
            : "\(batches) batches in History still have items in the \(TrashWording.name); their Put Back stops working."
    }

    private func empty() async {
        working = true
        failure = nil
        model.diskSpace.emptying = true
        let outcome = await TrashEmptier.empty(roots: model.roots, using: model.commands)
        await model.diskSpace.refresh(trash: true)
        model.diskSpace.emptying = false
        working = false
        switch outcome {
        case .emptied: dismiss()
        case .failed(let reason):
            failures += 1
            failure = reason
        }
    }
}
