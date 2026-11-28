import AppKit
import HousekeepingCore
import os
import SwiftUI

/// State of the Performance module: maintenance tasks, login items and launchd items.
/// Anything that changes the system runs only from a confirm button (`UserConfirmation`).
@MainActor @Observable
final class PerformanceModel {
    enum Phase { case landing, scanning, results }
    enum Section: String, CaseIterable { case maintenance, loginItems, backgroundItems }

    struct PendingLaunchAction: Identifiable {
        let action: LaunchItemAction
        let item: LaunchItem
        var id: String { "\(action.rawValue)|\(item.id)" }
    }

    struct Message: Equatable {
        let text: String
        let isError: Bool
    }

    private let log = Logger(subsystem: "app.housekeeping", category: "performance")
    let roots: Roots
    /// Read-only commands. In development builds under a fixture root this answers from fixture files.
    let reader: any CommandRunning
    let changer: SystemChanger
    let store: MaintenanceStore
    let trash: TrashService
    let history: HistoryStore
    let ignoreRules: () -> [IgnoreRule]

    var phase: Phase = .landing
    var section: Section = .maintenance
    var currentPath = ""
    var report: PerformanceReport? {
        didSet { onBadgeChange?(badge); if let report { onReport?(report) } }
    }
    /// Design v2 sidebar badge: set by the root view to write `AppModel.moduleBadges[.performance]`.
    @ObservationIgnored var onReport: ((PerformanceReport) -> Void)?
    @ObservationIgnored var onBadgeChange: ((String?) -> Void)? {
        didSet { onBadgeChange?(badge) }
    }
    var tasks: [MaintenanceTaskState] = []
    var selectedTasks: Set<MaintenanceTaskID> = []
    var infoTask: MaintenanceTaskID?
    var confirmingTasks = false
    var runningTask: MaintenanceTaskID?
    var outcomes: [MaintenanceTaskID: StepOutcome] = [:]
    var loginItems: LoginItemsResult?
    var loadingLoginItems = false
    var pendingLaunchAction: PendingLaunchAction?
    /// A new message or a dismissal drops the Undo, so it never sits next to another action's text (M22 D4).
    var launchMessage: Message? {
        didSet {
            lastRemoval = nil
            if let launchMessage { Announce.post(launchMessage.text) } // removal and Undo results (M22 VO-1)
            if launchMessage?.isError == true { errorCount += 1 }
        }
    }
    var lastRemoval: TrashOutcome?
    var busyItem: String?
    /// Undo is putting a launch item back (M25): the banner shows a spinner meanwhile. Cleared however it ends.
    private(set) var undoing = false
    /// Counts every error message, so the banner shakes once per new one (M25).
    private(set) var errorCount = 0

    init(roots: Roots, commands: any CommandRunning, trash: TrashService, history: HistoryStore,
         ignoreRules: @escaping () -> [IgnoreRule]) {
        self.roots = roots
        reader = roots.readOnlyRunner(commands)
        // Development builds under a fixture root execute nothing that changes the system (simulated instead).
        changer = SystemChanger(runner: commands, roots: roots, helper: trash.helper) // M8: helper when on
        store = MaintenanceStore(roots: roots)
        self.trash = trash
        self.history = history
        self.ignoreRules = ignoreRules
    }

    // MARK: Scan (read-only)

    func scan() {
        phase = .scanning
        currentPath = roots.home("Library/LaunchAgents").path
        let scanner = PerformanceScanner(roots: roots, runner: reader, ignore: ignoreRules())
        Task {
            let report = await scanner.scan()
            self.report = report
            refreshTasks()
            phase = .results
            Announce.post("Scan finished")
        }
    }

    func refreshTasks() {
        guard let report else { return }
        tasks = MaintenancePlanner.states(estimates: report.estimates, store: store)
        selectedTasks = selectedTasks.filter { id in tasks.first { $0.id == id }?.unavailable == nil }
    }

    var launchItems: [LaunchItem] { report?.launchItems.items ?? [] }

    /// The sidebar badge: how many background items the last check flagged (nil before a check, and when none are).
    var badge: String? {
        guard report != nil else { return nil }
        return BadgeText.count(launchItems.filter(\.isFlagged).count)
    }
    var storeError: String? { store.lastError }

    // MARK: Maintenance

    func toggle(_ task: MaintenanceTaskState) {
        guard task.unavailable == nil, runningTask == nil else { return }
        if selectedTasks.contains(task.id) { selectedTasks.remove(task.id) } else { selectedTasks.insert(task.id) }
    }

    /// Selected tasks in catalog order, with their exact steps (for the confirmation sheet).
    var plannedTasks: [(info: MaintenanceTaskInfo, steps: [SystemStep])] {
        guard let estimates = report?.estimates else { return [] }
        return tasks.filter { selectedTasks.contains($0.id) }
            .map { ($0.info, MaintenancePlanner.steps(for: $0.id, estimates: estimates)) }
    }

    /// Confirmed by the user: run the selected tasks one after another.
    func runSelectedTasks(_ confirmation: UserConfirmation) {
        guard let estimates = report?.estimates, runningTask == nil else { return }
        confirmingTasks = false
        let queue = tasks.map(\.id).filter(selectedTasks.contains)
        let runner = MaintenanceRunner(changer: changer, store: store)
        Task {
            for task in queue {
                runningTask = task
                outcomes[task] = nil
                let outcome = await runner.run(task, estimates: estimates, confirmed: confirmation) {
                    await MainActor.run { LiveApps.bundleIDs }
                }
                outcomes[task] = outcome
                record(task, outcome)
            }
            runningTask = nil
            selectedTasks.removeAll()
            refreshTasks()
            let failed = queue.filter { if case .failed = outcomes[$0] { true } else { false } }.count
            Announce.post("Ran \(queue.count == 1 ? "1 task" : "\(queue.count) tasks")" + (failed == 0 ? "" : ", \(failed) failed"))
        }
    }

    /// Tasks the menu-bar window runs on its own confirmation (M17): they need no estimates.
    static let quickTasks: Set<MaintenanceTaskID> = [.flushDNS, .freeMemory]

    /// Runs one quick task, confirmed in the menu-bar window. Same changer (helper or password prompt, simulated
    /// under a development root), last-run record and History entry as the Maintenance list.
    func runQuickTask(_ task: MaintenanceTaskID, confirmed: UserConfirmation) async -> StepOutcome {
        guard Self.quickTasks.contains(task) else { return .blocked("That task runs from Performance › Maintenance.") }
        let outcome = await MaintenanceRunner(changer: changer, store: store)
            .run(task, estimates: MaintenanceEstimates(), confirmed: confirmed) { [] }
        record(task, outcome)
        refreshTasks()
        return outcome
    }

    /// False when the task would run through Housekeeper's helper (no password prompt).
    func asksForPassword(_ task: MaintenanceTaskID) -> Bool {
        MaintenancePlanner.steps(for: task, estimates: MaintenanceEstimates()).contains {
            $0.needsAdmin && !changer.runsThroughHelper($0)
        }
    }

    private func record(_ task: MaintenanceTaskID, _ outcome: StepOutcome) {
        log.notice("maintenance \(task.rawValue, privacy: .public): \(outcome.message, privacy: .public)")
        guard outcome.isSuccess else { return }
        history.append(HistoryEntry(module: .performance, action: MaintenanceCatalog.info(task).title, count: 1, bytes: 0))
    }

    // MARK: Login items (read-only, asks for a password, so only on click)

    func loadLoginItems() {
        guard !loadingLoginItems else { return }
        loadingLoginItems = true
        let reader = reader
        Task {
            loginItems = await LoginItemsReader.read(runner: reader)
            loadingLoginItems = false
        }
    }

    func openLoginItemsSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
    }

    // MARK: Launch items

    func request(_ action: LaunchItemAction, _ item: LaunchItem) {
        guard LaunchItemActions.isAvailable(action, for: item) else { return }
        pendingLaunchAction = PendingLaunchAction(action: action, item: item)
    }

    func perform(_ pending: PendingLaunchAction, _ confirmation: UserConfirmation) {
        pendingLaunchAction = nil
        busyItem = pending.item.id
        let actions = LaunchItemActions(changer: changer, trash: trash)
        Task {
            let outcome = await actions.perform(pending.action, on: pending.item, confirmed: confirmation)
            busyItem = nil
            launchMessage = Message(text: outcome.message, isError: !outcome.succeeded)
            if let moved = outcome.trash, !moved.moved.isEmpty {
                lastRemoval = moved
                history.append(HistoryEntry(module: .performance, action: "Removed launch item",
                                            count: moved.moved.count, bytes: moved.bytesFreed, batch: moved.batch))
            }
            if outcome.succeeded { await rescanLaunchItems() }
        }
    }

    func undoLastRemoval() {
        guard let removal = lastRemoval, !undoing else { return }
        lastRemoval = nil
        let trash = trash
        undoing = true
        Task {
            let undo = await Task.detached { trash.undo(batch: removal.batch) }.value
            history.append(HistoryEntry(module: .performance, action: "Put back from Trash",
                                        count: undo.restored.count, bytes: undo.restored.reduce(0) { $0 + $1.bytes },
                                        restoredBatch: removal.batch))
            launchMessage = undo.failures.isEmpty
                ? Message(text: "Put back. It starts again at the next login.", isError: false)
                : Message(text: undo.failures.map(\.reason).joined(separator: " "), isError: true)
            undoing = false
            await rescanLaunchItems()
        }
    }

    private func rescanLaunchItems() async {
        let scanner = PerformanceScanner(roots: roots, runner: reader, ignore: ignoreRules())
        report = await scanner.scan()
        refreshTasks()
    }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
}
