import AppKit
import HousekeepingCore
import SwiftUI

/// The app list, its facets and selection, component lookups and the uninstall itself.
@MainActor @Observable
final class UninstallerModel {
    enum Facet: Hashable {
        case all, unused, suspicious, selected, appStore, otherSources, vendor(String)
    }
    enum SortKey: String, CaseIterable { case name = "Name", size = "Size", lastOpened = "Last Opened" }
    enum Step: Equatable { case list, preparing, quitting, moving, summary, quitFailed([String]) }
    enum ForgetState: Equatable { case idle, running, done(Int), failed(String) }

    let roots: Roots
    private let trash: TrashService
    private let history: HistoryStore
    private let commands: any CommandRunning

    var apps: [AppRecord] = [] {
        didSet { appsVersion &+= 1 } // the derived lists below key on it (M26 P20)
    }
    var unreadableFolders: [URL] = []
    var measuringSizes = false
    var facet: Facet = .all
    var search = ""
    var sort: SortKey = .name
    var selection: Set<String> = []
    var expanded: Set<String> = []
    /// Discovered (then measured) components per app ID.
    var components: [String: [AppComponent]] = [:]
    var componentSelection: [String: Set<String>] = [:]
    var measuring: Set<String> = []
    var runningIDs: Set<String> = []
    /// Non-nil shows the confirmation sheet.
    var pendingPlans: [UninstallPlan]?
    var step: Step = .list
    /// M14: how each item of the pending plans would leave (nil while it's being checked).
    var preflight: UninstallPreflight?
    var actDone = 0
    var actTotal = 0
    var actCurrent = ""
    /// M14: each item as it's handled (moved, failed, skipped), in order.
    var itemResults: [UninstallItemResult] = []
    /// M14: Stop was clicked; the run stops after the current item.
    var stopRequested = false
    var report: UninstallReport?
    var outcome: UninstallOutcome?
    var undoOutcome: UndoOutcome?
    /// An Undo is running: the button is disabled and a second click does nothing (M22 D2).
    var undoing = false
    var forgetState: ForgetState = .idle

    @ObservationIgnored private var finderTask: Task<ComponentFinder, Never>?
    @ObservationIgnored private var preflightTask: Task<UninstallPreflight, Never>?
    @ObservationIgnored private var stopper: UninstallStop?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(roots: Roots, trash: TrashService, history: HistoryStore, commands: any CommandRunning) {
        self.roots = roots
        self.trash = trash
        self.history = history
        self.commands = commands
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunning() }
            })
        }
    }

    // MARK: Loading

    func load(_ listing: AppListing) {
        apps = listing.apps
        unreadableFolders = listing.unreadableFolders
        selection = selection.filter { id in apps.contains { $0.id == id && $0.canUninstall } }
        components = [:]
        componentSelection = [:]
        refreshRunning()
        resetFinder()
        let current = apps
        measuringSizes = true
        Task {
            let exact = await runBlocking { AppLister.measured(current) }
            let sizes = Dictionary(exact.map { ($0.id, $0.allocatedSize) }, uniquingKeysWith: { first, _ in first })
            // One write, not one per app: each would re-run every row (M26 P20).
            apps = apps.map { app in
                guard let size = sizes[app.id] else { return app }
                var measured = app
                measured.allocatedSize = size
                return measured
            }
            measuringSizes = false
        }
    }

    func reload() {
        let roots = roots
        Task { load(await runBlocking { AppLister(roots: roots).list() }) }
    }

    /// The Library listing is taken once per list (and again after an uninstall changes it).
    private func resetFinder() {
        let roots = roots
        let commands = commands
        finderTask = Task.detached {
            let finder = ComponentFinder(roots: roots, runner: commands)
            await finder.prefetchReceipts()
            return finder
        }
    }

    func refreshRunning() {
        let running = AppTerminator.runningBundlePaths()
        runningIDs = Set(apps.filter { running.contains(PathUtils.realPath($0.url.path) ?? $0.url.path) }.map(\.id))
    }

    // MARK: Facets

    /// M26 P20: the derived lists are built once per change of their inputs (see UninstallerListing.swift); the
    /// getters still read those inputs, so views keep tracking them.
    @ObservationIgnored private var appsVersion = 0
    @ObservationIgnored private var listing = UninstallerListing()

    func apps(in facet: Facet) -> [AppRecord] {
        switch facet {
        case .all: apps
        case .unused: apps.filter { $0.isUnused() }
        case .suspicious: apps.filter(\.signing.isSuspicious)
        case .selected: apps.filter { selection.contains($0.id) }
        case .appStore: apps.filter(\.isAppStore)
        case .otherSources: apps.filter { !$0.isAppStore }
        case .vendor(let key): apps.filter { $0.vendorKey == key }
        }
    }

    /// How many apps a facet lists (cached per app list; Selected follows the selection directly).
    func count(in facet: Facet) -> Int {
        if case .selected = facet { return apps(in: .selected).count }
        return listing.count(of: facet, version: appsVersion) { apps(in: facet).count }
    }

    /// Vendors by number of apps, then name.
    var vendors: [Vendor] {
        listing.vendors(version: appsVersion) { UninstallerListing.vendors(of: apps) }
    }

    var visibleApps: [AppRecord] {
        let key = UninstallerListing.Key(apps: appsVersion, search: search, facet: facet, sort: sort)
        return listing.visibleApps(key) { UninstallerListing.visibleApps(apps(in: facet), search: search, sort: sort) }
    }

    // MARK: Selection and components

    func toggle(_ app: AppRecord) {
        guard app.canUninstall else { return }
        if selection.contains(app.id) { selection.remove(app.id) } else { selection.insert(app.id) }
    }

    var selectedApps: [AppRecord] { apps.filter { selection.contains($0.id) } }

    /// Bundle sizes plus whatever components are already known and selected.
    var selectedSize: Int64 {
        selectedApps.reduce(0) { total, app in
            let extra = (components[app.id] ?? []).filter {
                $0.kind != .binaries && $0.canTrash && componentSelection[app.id, default: []].contains($0.id)
            }
            return total + app.allocatedSize + extra.reduce(0) { $0 + $1.allocatedSize }
        }
    }

    func toggleExpanded(_ app: AppRecord) {
        if expanded.contains(app.id) {
            expanded.remove(app.id)
        } else {
            expanded.insert(app.id)
            Task { await loadComponents(app) }
        }
    }

    /// Discovery first (fast), then sizes and package receipts.
    func loadComponents(_ app: AppRecord) async {
        guard components[app.id] == nil, !measuring.contains(app.id), let finderTask else { return }
        measuring.insert(app.id)
        let finder = await finderTask.value
        let discovered = await runBlocking { finder.discover(app) }
        components[app.id] = discovered
        componentSelection[app.id] = UninstallPlan.recommendedSelection(discovered)
        let measured = await runBlocking { finder.measure(discovered) }
        let receipts = await finder.receiptComponents(for: app)
        components[app.id] = measured + receipts
        measuring.remove(app.id)
    }

    /// Components count as selected only while their app is selected (they go with the app).
    func isComponentSelected(_ component: AppComponent, of app: AppRecord) -> Bool {
        guard selection.contains(app.id) else { return false }
        return component.kind == .binaries || componentSelection[app.id, default: []].contains(component.id)
    }

    /// Ticking a component of an unselected app selects the app with that component.
    func toggle(_ component: AppComponent, of app: AppRecord) {
        guard component.kind != .binaries else { return toggle(app) }
        guard app.canUninstall, component.canTrash || component.packageID != nil else { return }
        var chosen = componentSelection[app.id, default: []]
        if !selection.contains(app.id) {
            selection.insert(app.id)
            chosen.insert(component.id)
        } else if chosen.contains(component.id) {
            chosen.remove(component.id)
        } else {
            chosen.insert(component.id)
        }
        componentSelection[app.id] = chosen
    }

    // MARK: Uninstall

    /// Loads every selected app's components, then shows the confirmation, which checks (M14) how each item would leave.
    func requestUninstall() {
        let chosen = selectedApps.filter(\.canUninstall)
        guard !chosen.isEmpty else { return }
        step = .preparing
        Task {
            for app in chosen {
                await loadComponents(app)
                while measuring.contains(app.id) { try? await Task.sleep(for: .milliseconds(50)) }
            }
            let plans = chosen.compactMap { app in
                UninstallPlan(app: app, components: components[app.id] ?? [],
                              selected: componentSelection[app.id] ?? UninstallPlan.recommendedSelection(components[app.id] ?? []))
            }
            pendingPlans = plans
            step = .list
            runPreflight()
        }
    }

    /// Classifies the pending plans' items: as you, through the helper, needs the helper, or blocked. Asks the helper
    /// for its status (bounded) only when an item needs it. Runs again after the helper is installed or repaired.
    func runPreflight() {
        guard let plans = pendingPlans else { return }
        preflight = nil
        let trash = trash
#if HOUSEKEEPER_DEV
        let preview = previewHelperDown // screenshots (UninstallPreview.swift)
#endif
        let task = Task.detached { () -> UninstallPreflight in
            let check = UninstallPreflight.check(plans, trash: trash)
#if HOUSEKEEPER_DEV
            if preview { return Self.helperDownPreview(check) }
#endif
            return check
        }
        preflightTask = task
        Task {
            let check = await task.value
            guard preflightTask == task, pendingPlans?.map(\.id) == plans.map(\.id) else { return }
            preflight = check
        }
    }

    /// The user confirmed: quit the apps that can go, stop if one won't quit, then move items one by one, skipping
    /// those the pre-flight said can't move now. Stop takes effect after the current item.
    func confirmUninstall() {
        guard let plans = pendingPlans, !plans.isEmpty, let task = preflightTask else { return }
        pendingPlans = nil
        Task {
            let check = await task.value
            guard !check.startable.isEmpty else { return }
            step = .quitting
            let stillRunning = await AppTerminator.quit(check.startable.map(\.plan.app))
            guard stillRunning.isEmpty else {
                step = .quitFailed(stillRunning)
                refreshRunning()
                return
            }
            step = .moving
            actDone = 0
            actTotal = check.totalItems
            actCurrent = ""
            itemResults = []
            stopRequested = false
            let stopper = UninstallStop()
            self.stopper = stopper
#if HOUSEKEEPER_DEV
            let stopAfter = previewStopAfter // screenshots (UninstallPreview.swift)
            let pace = previewPace
#endif
            let trash = trash
            let report = await Task.detached {
                trash.uninstall(check, stop: stopper) { event in
                    Task { @MainActor in self.apply(event) }
#if HOUSEKEEPER_DEV
                    guard case .finished(let result) = event else { return }
                    if let stopAfter, result.id + 1 >= stopAfter, !stopper.isStopped {
                        stopper.stop()
                        Task { @MainActor in self.stopRequested = true }
                    }
                    let attempted: Bool = if case .skipped = result.outcome { false } else { true }
                    if let pace, attempted { Thread.sleep(forTimeInterval: pace) }
#endif
                }
            }.value
            self.stopper = nil
            finish(report)
        }
    }

    /// Stop after the item being moved now.
    func stopUninstall() {
        guard step == .moving, !stopRequested else { return }
        stopRequested = true
        stopper?.stop()
    }

    private func apply(_ event: UninstallEvent) {
        guard step == .moving else { return }
        switch event {
        case .starting(_, let total, let path, _):
            actTotal = total
            actCurrent = path
        case .finished(let result):
            if !itemResults.contains(where: { $0.id == result.id }) {
                itemResults.append(result)
                itemResults.sort { $0.id < $1.id }
            }
            actDone = itemResults.count
        }
    }

    private func finish(_ report: UninstallReport) {
        let outcome = report.outcome
        let appCount = outcome.removedApps.count
        let action = "Uninstalled \(appCount == 1 ? "1 app" : "\(appCount) apps")" + (report.wasStopped ? " (stopped)" : "")
        history.append(HistoryEntry(module: .applications, action: action,
                                    count: outcome.trash.moved.count, bytes: outcome.trash.bytesFreed,
                                    batch: outcome.trash.batch))
        let removed = Set(outcome.removedApps.map(\.id))
        apps.removeAll { removed.contains($0.id) }
        selection.subtract(removed)
        expanded.subtract(removed)
        components = [:]
        resetFinder()
        itemResults = report.items
        actDone = report.items.count
        self.report = report
        self.outcome = outcome
        undoOutcome = nil
        forgetState = .idle
        step = .summary
        Announce.post(action + (outcome.trash.failures.isEmpty ? "" : ", \(outcome.trash.failures.count) couldn't be moved"))
    }

    func undo() {
        guard let outcome, !undoing else { return }
        undoing = true
        let trash = trash
        Task {
            let undo = await Task.detached { trash.undo(batch: outcome.trash.batch) }.value
            history.append(HistoryEntry(module: .applications, action: "Put back from Trash", count: undo.restored.count,
                                        bytes: undo.restored.reduce(0) { $0 + $1.bytes }, restoredBatch: outcome.trash.batch))
            undoOutcome = undo
            undoing = false
            Announce.putBack(undo)
            reload()
        }
    }

    /// Forgets package receipts of removed apps. Needs administrator rights; runs only on click.
    func forgetReceipts() {
        guard let ids = outcome?.receiptsToForget, !ids.isEmpty else { return }
        forgetState = .running
        let commands = commands
        let helper = trash.helper // M8: forgets through the helper when it's on
        Task {
            switch await PackageReceipts.forget(ids, runner: commands, helper: helper) {
            case .success:
                forgetState = .done(ids.count)
                history.append(HistoryEntry(module: .applications, action: "Forgot package receipts", count: ids.count, bytes: 0))
            case .failure(let error):
                forgetState = .failed(error.description)
            }
        }
    }

    func finish() {
        outcome = nil
        report = nil
        undoOutcome = nil
        itemResults = []
        step = .list
    }
}
