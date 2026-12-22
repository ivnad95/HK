import HousekeepingCore
import SwiftUI

struct MaintenanceSection: View {
    @Bindable var model: PerformanceModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = model.storeError {
                Banner(symbol: "exclamationmark.triangle", text: error, tint: Palette.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 10) {
                let ordered = model.tasks.filter { $0.unavailable == nil } + model.tasks.filter { $0.unavailable != nil }
                ForEach(ordered, id: \.id) { task in
                    TaskCard(model: model, task: task)
                }
            }
        }
        .id(PerformanceModel.Section.maintenance.rawValue)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Maintenance")
        .sheet(item: Binding(get: { model.infoTask.map(InfoTarget.init) }, set: { model.infoTask = $0?.id })) { target in
            TaskInfoSheet(model: model, taskID: target.id)
        }
        .sheet(isPresented: $model.confirmingTasks) { RunTasksSheet(model: model) }
    }
}

private struct InfoTarget: Identifiable {
    let id: MaintenanceTaskID
}

private struct TaskCard: View {
    let model: PerformanceModel
    let task: MaintenanceTaskState
    @State private var infoHover = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let selected = model.selectedTasks.contains(task.id)
        let accent = ModuleStyle.of(.performance).accent
        let enabled = task.unavailable == nil && model.runningTask == nil
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: task.info.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(selected ? Palette.mint : accent)
                    .frame(width: 24)
                Text(task.info.title).font(TypeScale.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if task.info.needsAdmin {
                    Image(systemName: "person.badge.key")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.secondary)
                        .help("Requires administrator approval")
                }
                Spacer(minLength: 0)
                SelectBox(checked: selected, enabled: enabled, label: task.info.title) { model.toggle(task) }
            }
            footer.padding(.leading, 34)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            shape.fill(selected ? accent.opacity(0.16) : Palette.backgroundInk.opacity(0.64))
                .overlay(shape.strokeBorder(selected ? accent : Palette.stroke, lineWidth: selected ? 1.5 : 1))
        }
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : Motion.snappy, value: selected)
        .onTapGesture { model.toggle(task) }
        .help(task.info.whenItHelps)
        .contextMenu {
            Button(selected ? "Deselect" : "Select") { model.toggle(task) }.disabled(!enabled)
            Button("About \(task.info.title)…") { model.infoTask = task.id }
        }
        // One element per task: title, then state, cost and last run; checkbox and ⓘ become actions.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isToggle) // clicking toggles; VoiceOver gets the same default action (M22 VO-4)
        .accessibilityAction { model.toggle(task) }
        .accessibilityLabel(task.info.title)
        .accessibilityValue(accessibilityValue(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityActions {
            if enabled {
                Button(selected ? "Deselect" : "Select") { model.toggle(task) }
            }
            Button("About \(task.info.title)") { model.infoTask = task.id }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Group {
                if model.runningTask == task.id {
                    HStack(spacing: 6) { WorkingSpinner(); Text("Running…").font(TypeScale.caption).workingText() }
                        .transition(.opacity)
                } else if let outcome = model.outcomes[task.id] {
                    StepOutcomeLabel(outcome: outcome)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                } else {
                    if task.unavailable != nil || task.info.warning != nil {
                        chip
                    } else {
                        Text(task.estimate ?? task.info.whenItHelps)
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            Button { model.infoTask = task.id } label: {
                Image(systemName: "info.circle")
                    .font(TypeScale.subtitle)
                    .foregroundStyle(infoHover ? Palette.cream : Palette.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Palette.cream.opacity(infoHover ? 0.10 : 0)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { infoHover = $0 }
            .help("What it does, when it helps, risks and the exact command")
            .accessibilityLabel("About \(task.info.title)")
        }
        .frame(minHeight: 24)
        .animation(reduceMotion ? nil : Motion.spring, value: model.runningTask == task.id)
        .animation(reduceMotion ? nil : Motion.spring, value: model.outcomes[task.id])
    }

    /// The one chip: why it can't run, else its risk. (What it would free is shown under the title.)
    @ViewBuilder private var chip: some View {
        if let reason = task.unavailable {
            Chip(text: reason, symbol: task.needsFullDiskAccess ? "lock" : "minus.circle",
                 tint: task.needsFullDiskAccess ? Palette.warning : Palette.tertiary)
                .help(reason)
        } else if let warning = task.info.warning {
            Chip(text: warning, symbol: "exclamationmark.triangle", tint: Palette.warning)
                .help(warning)
        }
    }

    private func accessibilityValue(selected: Bool) -> String {
        var parts = [task.unavailable.map { "unavailable: \($0)" } ?? (selected ? "selected" : "not selected")]
        if model.runningTask == task.id { parts.append("running") } else if let outcome = model.outcomes[task.id] {
            parts.append(outcome.shortLabel)
        }
        if let estimate = task.estimate { parts.append(estimate) }
        if task.info.needsAdmin { parts.append("needs administrator password") }
        if let warning = task.info.warning, task.unavailable == nil { parts.append(warning) }
        parts.append(Format.lastRun(task.lastRun))
        parts.append(task.info.whenItHelps)
        return parts.joined(separator: ", ")
    }
}

extension StepOutcome {
    /// The command failed or was blocked; a cancelled prompt was the user's own choice (M25: only these shake).
    var isFailure: Bool {
        switch self {
        case .failed, .blocked: true
        default: false
        }
    }

    /// The words `StepOutcomeLabel` shows, for VoiceOver.
    var shortLabel: String {
        switch self {
        case .succeeded: return "done"
#if HOUSEKEEPER_DEV
        case .simulated: return "simulated"
#endif
        case .cancelled: return "cancelled"
        case .blocked(let reason), .failed(let reason): return reason
        }
    }
}

/// What a command did: a symbol (one bounce when it appears) and a short word, or the reason it didn't run.
struct StepOutcomeLabel: View {
    let outcome: StepOutcome
    @State private var shown = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    private var look: (symbol: String, tint: Color, text: String) {
        switch outcome {
        case .succeeded: return ("checkmark.circle.fill", Palette.mint, "Done")
#if HOUSEKEEPER_DEV
        case .simulated: return ("testtube.2", Palette.mint, "Simulated")
#endif
        case .cancelled: return ("xmark.circle", Palette.secondary, "Cancelled")
        case .blocked(let reason): return ("hand.raised.fill", Palette.warning, reason)
        case .failed(let reason): return ("exclamationmark.circle.fill", Palette.warning, reason)
        }
    }

    var body: some View {
        let (symbol, tint, text) = look
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol).symbolEffect(.bounce, value: shown)
        }
        .font(TypeScale.caption.weight(.medium))
        .foregroundStyle(tint)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
        .help(outcome.message)
        .onAppear { if !reduceMotion { shown = true } }
    }
}

/// The info sheet: what the task does, when it helps, risks, and the exact command.
struct TaskInfoSheet: View {
    let model: PerformanceModel
    let taskID: MaintenanceTaskID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let info = MaintenanceCatalog.info(taskID)
        let state = model.tasks.first { $0.id == taskID }
        let steps = model.report.map { MaintenancePlanner.steps(for: taskID, estimates: $0.estimates) } ?? []
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                IconTile(symbol: info.symbol, accent: ModuleStyle.of(.performance).accent, size: 48, prominent: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.title).font(TypeScale.title).accessibilityAddTraits(.isHeader)
                    Text(Format.lastRun(state?.lastRun)).font(TypeScale.body).foregroundStyle(Palette.tertiary)
                }
            }
            section("What it does", info.whatItDoes)
            section("When it helps", info.whenItHelps)
            section("Risks", info.risks, tint: Palette.warning)
            HStack(spacing: 6) {
                if let estimate = state?.estimate { Chip(text: estimate, symbol: "gauge.with.dots.needle.50percent", tint: Palette.mint) }
                if info.needsAdmin { Chip(text: "Asks for an administrator password", symbol: "person.badge.key") }
                if let reason = state?.unavailable { Chip(text: reason, symbol: "minus.circle", tint: Palette.tertiary) }
            }
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionCaption("Runs")
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(steps.flatMap(\.commands).enumerated()), id: \.offset) { _, command in
                            Text(command.shellLine).font(TypeScale.mono).textSelection(.enabled)
                        }
                    }
                    .m5SheetInset()
                }
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                if let state, state.unavailable == nil {
                    let selected = model.selectedTasks.contains(taskID)
                    Button(selected ? "Deselect" : "Select Task") { model.toggle(state); dismiss() }
                        .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                }
            }
        }
        .m5SheetChrome(width: 520)
    }

    private func section(_ title: String, _ text: String, tint: Color = Palette.tertiary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(TypeScale.micro)
                .textCase(.uppercase)
                .tracking(0.9)
                .foregroundStyle(tint)
                .accessibilityAddTraits(.isHeader)
            Text(text).font(TypeScale.body).foregroundStyle(Palette.cream.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct RunTasksSheet: View {
    let model: PerformanceModel

    var body: some View {
        let planned = model.plannedTasks
        SystemStepConfirmSheet(
            title: planned.count == 1 ? "Run \(planned[0].info.title)?" : "Run \(planned.count) maintenance tasks?",
            message: planned.map(\.info.title).joined(separator: " · "),
            warnings: planned.compactMap { task in task.info.warning.map { "\(task.info.title): \($0)" } },
            steps: planned.flatMap(\.steps),
            confirmTitle: planned.count == 1 ? "Run Task" : "Run Tasks",
            throughHelper: model.changer.runsThroughHelper, // M8
            onConfirm: { model.runSelectedTasks(UserConfirmation()) },
            onCancel: { model.confirmingTasks = false })
    }
}
