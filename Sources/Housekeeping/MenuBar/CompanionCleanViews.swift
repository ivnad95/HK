import AppKit
import HousekeepingCore
import SwiftUI

/// The Clean area of the disk card, one view per step. Nothing moves until "Move to Trash" in the confirmation.
struct CompanionCleanPanel: View {
    let cleaner: CompanionCleaner
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            switch cleaner.phase {
            case .idle:
                CleanIdleRow(cleaner: cleaner).transition(.blurFade)
            case .scanning:
                CleanScanningRow(cleaner: cleaner).transition(.blurFade)
            case .found(let plan) where plan.isEmpty:
                CleanNothingFound(cleaner: cleaner, plan: plan).transition(.blurFade)
            case .found(let plan):
                CleanFoundView(cleaner: cleaner, plan: plan).transition(.blurFade)
            case .confirming(let plan):
                CleanConfirmView(cleaner: cleaner, plan: plan)
                    .transition(.blurFade.combined(with: .scale(scale: 0.96, anchor: .top)))
            case .cleaning(let plan):
                CleanWorkingRow(symbol: "trash", text: "Moving \(Format.items(plan.count)) to the \(TrashWording.name)…").transition(.blurFade)
            case .cleaned(let receipt):
                CleanDoneView(cleaner: cleaner, receipt: receipt).transition(.blurFade.combined(with: .scale(scale: 0.94)))
            case .undoing(let receipt):
                CleanWorkingRow(symbol: "arrow.uturn.backward", text: "Putting back \(Format.items(receipt.moved))…")
                    .transition(.blurFade)
            case .restored(let receipt, let restored, let failures):
                CleanRestoredView(cleaner: cleaner, receipt: receipt, restored: restored, failures: failures)
                    .transition(.blurFade.combined(with: .scale(scale: 0.94)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : Motion.spring, value: cleaner.phase)
    }
}

private struct CleanIdleRow: View {
    let cleaner: CompanionCleaner
    @State private var taps = 0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        HStack(spacing: Metrics.control) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Safe junk").font(TypeScale.rowTitle)
                Text("Caches and logs that apps rebuild").font(TypeScale.caption).foregroundStyle(CompanionInk.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button {
                taps += 1
                cleaner.scan()
            } label: {
                Label("Clean", systemImage: "sparkles")
                    .symbolEffect(.bounce, value: reduceMotion ? 0 : taps)
            }
            .buttonStyle(CompanionPillButtonStyle(tint: Palette.amber, prominent: true))
            .help("Looks for junk that's safe to remove. Nothing moves until you confirm.")
        }
    }
}

/// M25: the module's symbol under a variable-colour sweep (a symbol effect, no SwiftUI loop in a window that stays
/// open) and a count that rolls. Both still under Reduce Motion; the text carries the state.
private struct CleanScanningRow: View {
    let cleaner: CompanionCleaner
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        HStack(spacing: Metrics.control) {
            Image(systemName: ModuleStyle.of(.cleanup).symbol)
                .font(TypeScale.subtitle.weight(.semibold))
                .foregroundStyle(Palette.amber)
                .frame(width: 30, height: 30)
                .symbolEffect(.variableColor.iterative.reversing, isActive: !reduceMotion)
                .symbolEffectsRemoved(reduceMotion)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Looking for safe junk…").font(TypeScale.rowTitle)
                Text("\(cleaner.itemsVisited.formatted()) files checked")
                    .font(TypeScale.caption).monospacedDigit().foregroundStyle(CompanionInk.muted)
                    .rollingNumber(Double(cleaner.itemsVisited))
            }
            Spacer(minLength: 6)
            Button("Stop") { cleaner.cancelScan() }
                .buttonStyle(CompanionPillButtonStyle())
                .help("Stops looking. Nothing has been moved.")
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CleanFoundView: View {
    let cleaner: CompanionCleaner
    let plan: QuickCleanPlan
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.control) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.inset) {
                CountingBytes(bytes: plan.bytes)
                    .font(TypeScale.cardStat)
                    .foregroundStyle(Palette.amber)
                Text("of safe junk").font(TypeScale.rowDetail).foregroundStyle(CompanionInk.secondary)
                Spacer(minLength: 4)
                CloseButton(label: "Dismiss") { cleaner.done() }
            }
            VStack(spacing: Metrics.tight) {
                ForEach(Array(plan.top(3).enumerated()), id: \.element.id) { index, category in
                    CategoryRow(category: category, share: plan.bytes > 0 ? Double(category.bytes) / Double(plan.bytes) : 0)
                        .staggeredAppear(index)
                }
            }
            if plan.categories.count > 3 {
                Text("and \(plan.categories.count - 3) more \(plan.categories.count - 3 == 1 ? "category" : "categories")")
                    .font(TypeScale.caption).foregroundStyle(CompanionInk.muted)
            }
            if plan.needsAccess {
                Label("Some places need Full Disk Access to check.", systemImage: "lock.shield")
                    .font(TypeScale.caption).foregroundStyle(Palette.warning)
            }
            HStack(spacing: Metrics.compact) {
                Button {
                    cleaner.requestClean()
                } label: {
                    Label("Clean \(Format.bytes(plan.bytes))…", systemImage: "trash")
                }
                .buttonStyle(CompanionPillButtonStyle(tint: Palette.amber, prominent: true))
                Button("Review in Cleanup") { cleaner.companion?.openCleanup() }
                    .buttonStyle(CompanionPillButtonStyle())
                    .help("Opens Cleanup in the main window, with every category to review.")
            }
        }
    }
}

private struct CategoryRow: View {
    let category: QuickCleanPlan.Category
    let share: Double
    @State private var grown = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        HStack(spacing: Metrics.compact) {
            Image(systemName: category.symbol)
                .font(TypeScale.micro)
                .foregroundStyle(Palette.amber.opacity(0.9))
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(category.title).font(TypeScale.label.weight(.regular)).foregroundStyle(CompanionInk.primary).lineLimit(1)
            Spacer(minLength: 6)
            Capsule().fill(Palette.amber.opacity(0.55))
                .frame(width: 44 * (grown || reduceMotion ? max(share, 0.04) : 0.04), height: 4)
                .frame(width: 44, alignment: .leading)
                .accessibilityHidden(true)
            Text(Format.bytes(category.bytes)).font(TypeScale.note.weight(.medium)).monospacedDigit()
                .foregroundStyle(CompanionInk.secondary)
                .frame(minWidth: 58, alignment: .trailing)
        }
        .padding(.horizontal, Metrics.compact)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.cream.opacity(0.05)))
        .onAppear { Motion.perform(reduceMotion, Motion.chart.delay(0.25)) { grown = true } }
        .accessibilityElement(children: .combine)
    }
}

/// The required confirmation, inside the window: count, size, where it goes and that Undo exists.
private struct CleanConfirmView: View {
    let cleaner: CompanionCleaner
    let plan: QuickCleanPlan

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.control) {
            HStack(alignment: .top, spacing: Metrics.control) {
                Image(systemName: "trash.circle.fill")
                    .font(TypeScale.title.weight(.regular))
                    .foregroundStyle(Palette.amber)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Move \(Format.items(plan.count)) (\(Format.bytes(plan.bytes))) to the \(TrashWording.name)?")
                        .font(TypeScale.bodyStrong)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Only what Cleanup marks safe, like caches and logs. It goes to the \(TrashWording.name), and Undo is available here and in History.")
                        .font(TypeScale.caption).foregroundStyle(CompanionInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: Metrics.compact) {
                Spacer(minLength: 0)
                Button("Cancel") { cleaner.cancelConfirmation() }
                    .buttonStyle(CompanionPillButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button {
                    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                    cleaner.confirm()
                } label: {
                    Label("Move to \(TrashWording.name)", systemImage: "trash")
                }
                .buttonStyle(CompanionPillButtonStyle(tint: Palette.amber, prominent: true))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Metrics.inner)
        .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.amber.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).strokeBorder(Palette.amber.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Confirm moving \(Format.items(plan.count)) to the \(TrashWording.name)")
    }
}

/// M25: the symbol of the work (trash, put back) pulses while it runs; a symbol effect, not a spinner loop.
private struct CleanWorkingRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: Metrics.control) {
            CompanionWorkingSymbol(symbol: symbol)
            Text(text).font(TypeScale.rowDetail).foregroundStyle(CompanionInk.secondary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Metrics.tight)
        .accessibilityElement(children: .combine)
    }
}

private struct CleanDoneView: View {
    let cleaner: CompanionCleaner
    let receipt: QuickCleanReceipt
    @State private var undoTaps = 0
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.control) {
            HStack(spacing: Metrics.inner) {
                ResultMark(symbol: receipt.moved > 0 ? "checkmark" : "exclamationmark",
                           tint: receipt.moved > 0 ? Palette.mint : Palette.warning, sparks: receipt.moved > 0)
                VStack(alignment: .leading, spacing: Metrics.pair) {
                    CountingBytes(bytes: receipt.bytes, prefix: "Moved ", suffix: " to the \(TrashWording.name)")
                        .font(TypeScale.subtitle.weight(.semibold))
                    Text(Format.items(receipt.moved))
                        .font(TypeScale.caption).foregroundStyle(CompanionInk.muted)
                    if receipt.moved > 0 { TrashFreeNote(ink: CompanionInk.muted, font: TypeScale.caption) }
                }
                Spacer(minLength: 0)
            }
            Failures(failures: receipt.failures, verb: "couldn't be moved")
            HStack(spacing: Metrics.compact) {
                if receipt.moved > 0 {
                    Button {
                        undoTaps += 1
                        cleaner.undo()
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                            .symbolEffect(.bounce, value: reduceMotion ? 0 : undoTaps)
                    }
                    .buttonStyle(CompanionPillButtonStyle(tint: Palette.mint))
                    .help("Puts everything back where it was.")
                }
                Button("Open \(TrashWording.name)") { model.openTrash() }
                    .buttonStyle(CompanionPillButtonStyle())
                Spacer(minLength: 0)
                Button("Done") { cleaner.done() }
                    .buttonStyle(CompanionPillButtonStyle())
            }
        }
    }
}

private struct CleanRestoredView: View {
    let cleaner: CompanionCleaner
    let receipt: QuickCleanReceipt
    let restored: Int
    let failures: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.control) {
            HStack(spacing: Metrics.inner) {
                ResultMark(symbol: "arrow.uturn.backward", tint: Palette.mint)
                VStack(alignment: .leading, spacing: Metrics.pair) {
                    Text("Put back \(Format.items(restored))").font(TypeScale.subtitle.weight(.semibold))
                    Text(failures.isEmpty ? "Everything is where it was." : "Some items stayed in the \(TrashWording.name).")
                        .font(TypeScale.caption).foregroundStyle(CompanionInk.muted)
                }
                Spacer(minLength: 0)
                Button("Done") { cleaner.done() }
                    .buttonStyle(CompanionPillButtonStyle())
            }
            Failures(failures: failures, verb: "couldn't be put back")
        }
    }
}

private struct CleanNothingFound: View {
    let cleaner: CompanionCleaner
    let plan: QuickCleanPlan

    var body: some View {
        HStack(spacing: Metrics.inner) {
            ResultMark(symbol: "checkmark.seal", tint: Palette.mint)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text("No safe junk right now").font(TypeScale.bodyStrong)
                Text(plan.needsAccess ? "Some places need Full Disk Access to check." : "Caches and logs are tidy.")
                    .font(TypeScale.caption).foregroundStyle(plan.needsAccess ? Palette.warning : CompanionInk.muted)
            }
            Spacer(minLength: 0)
            Button("Done") { cleaner.done() }
                .buttonStyle(CompanionPillButtonStyle())
        }
    }
}

/// A tinted tile with a symbol that springs in with one burst ring; `sparks` adds one spark burst (success only, M25).
private struct ResultMark: View {
    let symbol: String
    let tint: Color
    var sparks = false
    @State private var shown = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        IconTile(symbol: symbol, accent: tint, size: 36, prominent: true)
            .background(BurstRing(color: tint))
            .background { if sparks { SparkBurst(tint: tint, size: 40) } }
            .scaleEffect(shown || reduceMotion ? 1 : 0.5)
            .opacity(shown || reduceMotion ? 1 : 0)
            .symbolEffect(.bounce, value: reduceMotion ? false : shown)
            .onAppear { Motion.perform(reduceMotion, Motion.pop) { shown = true } }
            .accessibilityHidden(true)
    }
}

private struct Failures: View {
    let failures: [String]
    let verb: String

    var body: some View {
        if !failures.isEmpty {
            Label("\(Format.items(failures.count)) \(verb)", systemImage: "exclamationmark.triangle")
                .font(TypeScale.caption).foregroundStyle(Palette.warning)
                .help(failures.prefix(8).joined(separator: "\n"))
                .shakeOnArrival() // M25: the row arrives with its result, so the one shake is keyed on arrival
        }
    }
}
