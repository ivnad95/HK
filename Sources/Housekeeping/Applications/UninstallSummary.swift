import HousekeepingCore
import SwiftUI

/// After an uninstall: what moved (with Undo and Done), what was skipped and what failed (M14), package receipts that
/// can be forgotten. After Undo: what was put back.
struct UninstallSummaryView: View {
    @Environment(AppModel.self) private var shell
    @Environment(\.reduceMotionEffective) private var reduceMotion
    let model: UninstallerModel
    @State private var confirmForget = false

    var body: some View {
        ZStack {
            if let undo = model.undoOutcome {
                VStack(spacing: 0) { undone(undo) }.transition(.blurFade)
            } else if let outcome = model.outcome {
                VStack(spacing: 0) { moved(outcome) }.transition(.blurFade)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Metrics.stateInset)
        .animation(reduceMotion ? nil : Motion.screen, value: model.undoOutcome == nil)
        // ⌘Z (M26 D10), while the Undo button is offered.
        .focusedSceneValue(\.undoCommand, ScreenCommand(title: "Undo Uninstall",
                                                      enabled: model.outcome != nil && model.undoOutcome == nil && !model.undoing) {
            model.undo()
        })
        .confirmationDialog("Forget package receipts?", isPresented: $confirmForget) {
            Button("Forget Receipts") { model.forgetReceipts() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("macOS keeps a record of each installer package. Forgetting it removes only that record (no files), can't be undone from HouseKeeper, and asks for your administrator password.")
        }
    }

    @ViewBuilder private func undone(_ undo: UndoOutcome) -> some View {
        StatusDisc(symbol: "arrow.uturn.backward", tint: undo.failures.isEmpty ? Palette.mint : Palette.warning,
                   sparks: undo.failures.isEmpty && !undo.restored.isEmpty)
        Text(ResultWording.putBackTitle(restored: undo.restored.count))
            .font(TypeScale.display)
            .monospacedDigit()
            .accessibilityAddTraits(.isHeader)
            .padding(.top, Metrics.stateTop)
        Text(ResultWording.putBackDetail(restored: undo.restored.count, failed: undo.failures.count))
            .font(TypeScale.subtitle)
            .foregroundStyle(Palette.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 520)
            .padding(.top, Metrics.compact)
        list(undo.failures, title: "\(Format.items(undo.failures.count)) couldn’t be put back", tint: Palette.warning)
        if undo.failures.contains(where: { $0.block == .needsFullDiskAccess }) {
            Button("Open Full Disk Access Settings") { shell.openFullDiskAccessSettings() }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, Metrics.gap)
        }
        Button("Done") { model.finish() }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .padding(.top, Metrics.block)
        if !undo.failures.isEmpty {
            Button { shell.openTrash() } label: {
                Label("Open \(TrashWording.name)", systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(LinkButtonStyle())
            .font(TypeScale.caption.weight(.medium))
            .padding(.top, Metrics.gap)
        }
    }

    @ViewBuilder private func moved(_ outcome: UninstallOutcome) -> some View {
        ViewThatFits(in: .vertical) {
            receiptDetails(outcome)
            ScrollView { receiptDetails(outcome) }
        }
        GlassGroup(spacing: Metrics.control) {
            HStack(spacing: Metrics.control) {
                if !outcome.trash.moved.isEmpty {
                    Button { model.undo() } label: {
                        if model.undoing { WorkingLabel("Putting back…", tint: Palette.mint) } else { Text("Undo") }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.undoing)
                    .accessibilityHint("Puts everything back from the \(TrashWording.name)")
                }
                Button("Done") { model.finish() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(model.undoing)
            }
        }
        .padding(.top, Metrics.block)
        .animation(reduceMotion ? nil : Motion.snappy, value: model.undoing)
        Button { shell.openTrash() } label: {
            Label("Open \(TrashWording.name)", systemImage: "arrow.up.forward.app")
        }
        .buttonStyle(LinkButtonStyle())
        .font(TypeScale.caption.weight(.medium))
        .disabled(model.undoing)
        .padding(.top, Metrics.gap)
    }

    private func receiptDetails(_ outcome: UninstallOutcome) -> some View {
        let succeeded = !outcome.removedApps.isEmpty
        let report = model.report
        let stopped = report?.wasStopped == true
        let skipped = report?.skipped ?? []
        let waitedForHelper = skipped.contains { $0.reason.contains("helper") }
        return VStack(spacing: 0) {
            if outcome.removedApps.count == 1, let app = outcome.removedApps.first,
               let moved = outcome.trash.moved.first(where: { $0.original == app.url.standardizedFileURL.path }) {
                AsyncAppIcon(source: .path(moved.trashed), size: 64, fallback: "app")
            } else {
                IconTile(symbol: succeeded ? "checkmark" : "exclamationmark", accent: succeeded ? Palette.mint : Palette.warning, size: 64)
            }
            Text(headline(outcome, succeeded: succeeded, stopped: stopped))
                .font(TypeScale.display)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .shakeOnArrival(!succeeded && !stopped) // a failure, not the user's own Stop
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Metrics.stateTop)
            Text(!outcome.trash.moved.isEmpty
                 ? "Moved \(Format.items(outcome.trash.moved.count)) (\(Format.bytes(outcome.trash.bytesFreed))) to the \(TrashWording.name). Empty the \(TrashWording.name) in Finder to get the space back, or put everything back with Undo."
                 : waitedForHelper
                    ? "Apps owned by the system need HouseKeeper's helper. Install or repair it in Settings › General, then try again."
                    : stopped ? "You stopped before anything was moved." : "The apps couldn't be moved. Apps owned by another account need HouseKeeper's helper, or Finder.")
                .font(TypeScale.subtitle)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .frame(maxWidth: 520)
                .padding(.top, Metrics.compact)
            if outcome.removedApps.count > 1 {
                ScrollView { Text(outcome.removedApps.map(\.name).joined(separator: ", ")).font(TypeScale.caption) }
                    .frame(maxHeight: 52)
            }
            if let report { counts(report).padding(.top, Metrics.gap) }
            failures(outcome.trash.failures)
            list(skipped, title: "\(Format.items(skipped.count)) skipped", tint: Palette.secondary)
            if !outcome.receiptsToForget.isEmpty {
                receipts(outcome.receiptsToForget).padding(.top, Metrics.header)
            }
        }
    }

    /// Package receipts of the removed apps: one quiet card with the state and, while idle, the one action.
    @ViewBuilder private func receipts(_ ids: [String]) -> some View {
        HStack(spacing: Metrics.inner) {
            IconTile(symbol: "doc.plaintext", accent: IconTile.neutral, size: 28)
            switch model.forgetState {
            case .idle:
                Text("\(Format.items(ids.count)) package receipt\(ids.count == 1 ? "" : "s") can be forgotten.").font(TypeScale.body)
                Button("Forget Receipts…") { confirmForget = true }.buttonStyle(SecondaryButtonStyle()).disabled(model.undoing)
            case .running:
                WorkingSpinner()
                Text("Waiting for administrator approval…").font(TypeScale.body).workingText()
            case .done(let count):
                Text("Forgot \(Format.items(count)).").font(TypeScale.body).foregroundStyle(Palette.mint)
            case .failed(let reason):
                Text("Receipts weren't forgotten: \(reason)").font(TypeScale.body).foregroundStyle(Palette.warning).lineLimit(2)
            }
        }
        .padding(.leading, Metrics.inner)
        .padding(.trailing, Metrics.gap)
        .padding(.vertical, Metrics.control)
        .glassSurface(cornerRadius: Metrics.glassRadius)
        .animation(reduceMotion ? nil : Motion.snappy, value: model.forgetState)
        .shake(on: forgetFailure)
    }

    /// Why receipts weren't forgotten, nil otherwise: a new reason shakes the card once.
    private var forgetFailure: String? {
        if case .failed(let reason) = model.forgetState { return reason }
        return nil
    }

    private func headline(_ outcome: UninstallOutcome, succeeded: Bool, stopped: Bool) -> String {
        guard succeeded else { return stopped ? "Uninstall stopped" : "Nothing was uninstalled" }
        let names = outcome.removedApps.count == 1 ? outcome.removedApps[0].name : "\(outcome.removedApps.count) apps"
        return stopped ? "Stopped after uninstalling \(names)" : "Uninstalled \(names)"
    }

    /// Moved · skipped · failed, each only when there is any.
    private func counts(_ report: UninstallReport) -> some View {
        HStack(spacing: Metrics.compact) {
            if !report.moved.isEmpty { Badge(text: "\(report.moved.count) moved", tint: Palette.mint) }
            if !report.skipped.isEmpty { Badge(text: "\(report.skipped.count) skipped") }
            if !report.failed.isEmpty { Badge(text: "\(report.failed.count) failed", tint: Palette.warning) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func failures(_ failures: [TrashFailure]) -> some View {
        if failures.contains(where: { $0.block == .needsFullDiskAccess }) {
            Button("Open Full Disk Access Settings") { shell.openFullDiskAccessSettings() }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, Metrics.gap)
        }
        list(failures, title: "\(Format.items(failures.count)) couldn't be moved", tint: Palette.warning)
    }

    @ViewBuilder private func list(_ failures: [TrashFailure], title: String, tint: Color) -> some View {
        if !failures.isEmpty {
            DisclosureGroup(title) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Metrics.inset) {
                        ForEach(failures) { failure in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(Format.path(failure.path, roots: model.roots)).font(TypeScale.caption).lineLimit(1).truncationMode(.middle)
                                Text(failure.reason).font(TypeScale.fine).foregroundStyle(Palette.tertiary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: 520)
            .padding(.top, Metrics.gap)
        }
    }
}
