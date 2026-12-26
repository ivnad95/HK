import HousekeepingCore
import SwiftUI

/// Review + confirm in one sheet: what moves (count + size), where it goes, and how to undo.
struct SpaceReviewSheet: View {
    @Bindable var model: SpaceLensModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let nodes = model.selectedNodes
        VStack(alignment: .leading, spacing: Metrics.header) {
            HStack(spacing: Metrics.gap) {
                IconTile(symbol: "trash", accent: Palette.amber, size: 48, prominent: true)
                    .symbolEffect(.bounce, value: nodes.count)
                    .symbolEffectsRemoved(reduceMotion)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Move \(Format.items(nodes.count)) to the \(TrashWording.name)?")
                        .font(TypeScale.title)
                        .rollingNumber(Double(nodes.count))
                        .accessibilityAddTraits(.isHeader)
                    Text(Format.bytes(model.selectedSize))
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .monospacedDigit()
                        .rollingNumber(Double(model.selectedSize))
                }
            }
            VStack(alignment: .leading, spacing: Metrics.inset) {
                SectionCaption("Selected").padding(.leading, Metrics.tight)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(nodes) { node in
                            ReviewRow(model: model, node: node) {
                                Motion.perform(reduceMotion, Motion.snappy) { model.selection.remove(node.id) }
                            }
                            .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .move(edge: .trailing))))
                        }
                    }
                    .padding(Metrics.tight)
                }
                .frame(maxHeight: 260)
                .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.panel))
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Selected")
            if !model.workingSelection.isEmpty { WorkingCaution(working: model.workingSelection) }
            Label("Nothing is deleted. You can put everything back with Undo until you empty the \(TrashWording.name).",
                  systemImage: "arrow.uturn.backward.circle")
                .font(TypeScale.body)
                .foregroundStyle(Palette.mint)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Metrics.control) {
                if !model.workChecked {
                    WorkingSpinner()
                    Text("Checking your projects…").font(TypeScale.caption).foregroundStyle(Palette.secondary).workingText()
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Move to \(TrashWording.name)") { model.confirmTrash() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(nodes.isEmpty || !model.workChecked) // M24: the work warning comes first
            }
        }
        .sheetChrome(.wide) // M26 D1
        .tint(Palette.amber)
        .animation(reduceMotion ? nil : Motion.snappy, value: nodes.count)
        .animation(reduceMotion ? nil : Motion.snappy, value: model.workingSelection.map(\.node.id))
        .animation(reduceMotion ? nil : Motion.snappy, value: model.workChecked)
        .onChange(of: nodes.isEmpty) { _, empty in if empty { dismiss() } }
        .task { await model.refreshWork() } // M24
    }
}

/// M24: "2 of these are in a project you're working on": Space Lens warns, and moves them anyway if you continue.
private struct WorkingCaution: View {
    let working: [(node: SpaceNode, reason: String)]

    var body: some View {
        let reasons = Array(Set(working.map(\.reason))).sorted()
        Label {
            Text((working.count == 1 ? "1 of these is in a project you're working on" : "\(working.count) of these are in projects you're working on")
                 + " (" + ListFormatter.localizedString(byJoining: reasons.map { $0.prefix(1).lowercased() + $0.dropFirst() })
                 + "). They move anyway if you continue.")
        } icon: {
            Image(systemName: "hammer")
        }
        .font(TypeScale.body)
        .foregroundStyle(Palette.warning)
        .fixedSize(horizontal: false, vertical: true)
        .transition(.opacity)
    }
}

/// One item in the review sheet: a list row with its path, its size and a "keep" button.
private struct ReviewRow: View {
    let model: SpaceLensModel
    let node: SpaceNode
    let keep: () -> Void
    @State private var hovering = false

    var body: some View {
        let tint = node.kind == .file ? LensColors.file : LensColors.accent
        ListRow(title: node.name, subtitle: model.path(of: node.id), icon: .tile(LensColors.symbol(for: node), tint),
                iconSize: 26, minHeight: 42, titleTruncation: .middle) {
            EmptyView()
        } trailing: {
            Text(Format.bytes(node.size))
                .font(TypeScale.rowDetail)
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .fixedSize()
            Button(action: keep) {
                Image(systemName: "xmark.circle.fill").font(TypeScale.subtitle).contentShape(Rectangle().inset(by: -5))
            }
                .buttonStyle(.plain)
                .foregroundStyle(hovering ? Palette.secondary : Palette.tertiary)
                .help("Keep this item")
                .accessibilityLabel("Keep \(node.name)")
        }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(node.name), \(Format.bytes(node.size))")
        .accessibilityValue(model.path(of: node.id))
        .accessibilityAction(named: "Keep") { keep() }
    }
}

struct SpaceActingView: View {
    let model: SpaceLensModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            StatusDisc(symbol: "trash", tint: Palette.amber)
            Text("Moving to the \(TrashWording.name)…")
                .font(TypeScale.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Metrics.stateTop)
            GlassProgressBar(fraction: Double(model.actDone) / Double(max(model.actTotal, 1)), step: model.actDone)
                .frame(width: 360)
                .padding(.top, Metrics.header)
                .accessibilityLabel("Progress")
                .accessibilityValue("\(model.actDone) of \(model.actTotal)")
            RollingCount(total: model.actTotal) { model.actDone }
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
                .padding(.top, Metrics.inset)
                .accessibilityHidden(true) // the bar reads it
            Text(Format.path(model.actCurrent, roots: model.roots))
                .font(TypeScale.caption.monospaced())
                .foregroundStyle(Palette.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)
                .padding(.top, Metrics.inner)
            Spacer()
        }
        .padding(Metrics.stateInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SpaceSummaryView: View {
    @Environment(AppModel.self) private var app
    let model: SpaceLensModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(spacing: Metrics.header) {
            Spacer()
            Group {
                if let undo = model.undoOutcome {
                    VStack(spacing: 0) { undone(undo) }.transition(.blurFade)
                } else if let result = model.lastResult {
                    VStack(spacing: 0) { moved(result) }.transition(.blurFade)
                }
            }
            if let error = model.ledgerError {
                Label {
                    Text(error).foregroundStyle(Palette.cream) // cream passes on the tinted glass (M22 CT-5)
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.warning)
                }
                    .font(TypeScale.body)
                    .padding(.horizontal, Metrics.gap)
                    .padding(.vertical, 7)
                    .glassCapsule(tint: Palette.warning.opacity(0.14))
            }
            Spacer()
        }
        .animation(reduceMotion ? nil : Motion.screen, value: model.undoOutcome != nil)
        .padding(Metrics.stateInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func moved(_ result: SpaceLensActions.TrashResult) -> some View {
        let outcome = result.outcome
        let succeeded = !outcome.moved.isEmpty
        StatusDisc(symbol: succeeded ? "checkmark" : "exclamationmark", tint: succeeded ? Palette.mint : Palette.warning,
                   sparks: succeeded && outcome.failures.isEmpty)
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
             ? "\(Format.items(outcome.moved.count)). The map is updated. Empty the \(TrashWording.name) in Finder to get the space back, or put everything back with Undo."
             : ResultWording.nothingMovedDetail(failed: outcome.failures.count + result.refused.count))
            .font(TypeScale.subtitle)
            .foregroundStyle(Palette.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 520)
            .padding(.top, Metrics.compact)
        failures(outcome.failures.map {
                    FailureLine(path: $0.path, reason: $0.block.map { "\($0.nextStep): \($0.reason)" } ?? $0.reason)
                 }
                 + result.refused.map { FailureLine(path: model.path(of: $0), reason: "Protected: Protected or no longer there, so it wasn't moved.") },
                 verb: "moved")
        if outcome.failures.contains(where: { $0.block == .needsFullDiskAccess }) {
            Button("Open Full Disk Access Settings") { app.openFullDiskAccessSettings() }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, Metrics.gap)
        }
        GlassGroup(spacing: Metrics.control) {
            HStack(spacing: Metrics.control) {
                if succeeded {
                    Button { model.undo() } label: {
                        if model.undoing { WorkingLabel("Putting back…", tint: Palette.mint) } else { Text("Undo") }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.undoing)
                    .accessibilityHint("Puts everything back from the \(TrashWording.name)")
                }
                Button("Back to Map") { model.backToMap() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.undoing)
            }
        }
        .padding(.top, Metrics.block)
        .animation(reduceMotion ? nil : Motion.snappy, value: model.undoing)
        Button { app.openTrash() } label: {
            Label("Open \(TrashWording.name)", systemImage: "arrow.up.forward.app")
        }
        .buttonStyle(LinkButtonStyle())
        .font(TypeScale.caption.weight(.medium))
        .padding(.top, Metrics.gap)
        .disabled(model.undoing)
    }

    @ViewBuilder private func undone(_ undo: UndoOutcome) -> some View {
        StatusDisc(symbol: "arrow.uturn.backward", tint: undo.failures.isEmpty ? Palette.mint : Palette.warning)
        Text(ResultWording.putBackTitle(restored: undo.restored.count))
            .font(TypeScale.display)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, Metrics.stateTop)
        Text(ResultWording.putBackDetail(restored: undo.restored.count, failed: undo.failures.count,
                                         allBack: "Everything is back where it was, and on the map."))
            .font(TypeScale.subtitle)
            .foregroundStyle(Palette.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 520)
            .padding(.top, Metrics.compact)
        failures(undo.failures.map { FailureLine(path: $0.path, reason: $0.reason) }, verb: "put back")
        if undo.failures.contains(where: { $0.block == .needsFullDiskAccess }) {
            Button("Open Full Disk Access Settings") { app.openFullDiskAccessSettings() }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, Metrics.gap)
        }
        Button("Back to Map") { model.backToMap() }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .padding(.top, Metrics.block)
        if !undo.failures.isEmpty {
            Button { app.openTrash() } label: {
                Label("Open \(TrashWording.name)", systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(LinkButtonStyle())
            .font(TypeScale.caption.weight(.medium))
            .padding(.top, Metrics.gap)
        }
    }

    @ViewBuilder private func failures(_ failures: [FailureLine], verb: String) -> some View {
        if !failures.isEmpty {
            FailureDisclosure(failures: failures, verb: verb, roots: model.roots)
                .padding(.horizontal, Metrics.section)
                .padding(.vertical, Metrics.control)
                .frame(maxWidth: 540)
                .glassSurface(cornerRadius: Metrics.glassRadius, tint: Palette.warning.opacity(0.08))
                .padding(.top, Metrics.gap)
                .shakeOnArrival()
        }
    }
}
