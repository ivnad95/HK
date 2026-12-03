import HousekeepingCore
import SwiftUI

/// Smart Care state beyond the shared `ModuleFlow`: which parts run, each part's live state,
/// and the last report (insights and duplicate sets).
@MainActor @Observable
final class SmartCareModel {
    enum PartState: Equatable {
        case waiting, scanning
        case done(SmartCarePartSummary)
    }

    let roots: Roots
    private let settingsStore: SettingsStore
    private let sources: SmartCareSources
    /// The app shell: settings (last run), Full Disk Access link, opening other modules. Set at registration.
    @ObservationIgnored weak var host: AppModel?
    @ObservationIgnored private(set) var flow: ModuleFlow!

    /// Parts of the current (or last) run, in display order.
    private(set) var scannedParts: [SmartCarePart] = []
    private(set) var partStates: [SmartCarePart: PartState] = [:]
    private(set) var report: SmartCareReport?
    /// The current run; late events from a stopped run are ignored.
    @ObservationIgnored private var runID = UUID()

    init(roots: Roots, trash: TrashService, history: HistoryStore, commands: any CommandRunning, settings: SettingsStore,
         memo: ContentMemo? = nil) {
        self.roots = roots
        settingsStore = settings
        // Same command use as each module (fixture answers under a development build's fixture root).
        let reader = roots.readOnlyRunner(commands)
        let overridden = roots.isOverridden
        let helper = trash.helper
        sources = .live(roots: roots, commands: commands, reader: reader,
                        isInstalledElsewhere: { overridden ? false : LaunchServicesLookup.isInstalled(bundleID: $0) },
                        cleanupOptions: {
                            await CleanupScanSetup.options(roots: roots, helper: helper, settings: settings.settings.cleanup)
                        },
                        memo: memo)
        flow = makeFlow(trash: trash, history: history)
    }

    /// The flow's selection keeps one copy of every duplicate set, now and right before moving.
    private func makeFlow(trash: TrashService, history: HistoryStore) -> ModuleFlow {
        let flow = ModuleFlow(module: .smartCare, trash: trash, history: history) { [self] progress in
            await self.run(progress)
        }
        flow.selectionConstraint = { [weak self, weak flow] old, proposed in
            guard let self, let sets = self.report?.sets, !sets.isEmpty else { return proposed }
            let present = flow.map { Set(($0.result?.allItems ?? []).map(\.id)) }
            return ClutterSelection.constrain(old: old, proposed: proposed, sets: sets, present: present)
        }
        flow.holdBack = { [weak self, weak flow] items in
            // M18: caches whose app is open now stay put, like in Cleanup; M24: so does current work; M24b: open files.
            let open = CleanupScanSetup.heldBack(items, work: flow?.pendingWork ?? WorkSignals(),
                                                 open: flow?.pendingOpen ?? OpenFileSet())
            guard let self, let sets = self.report?.sets else { return open }
            let openIDs = Set(open.map(\.item.id))
            let copies = SmartCareSelection.heldBack(items.filter { !openIDs.contains($0.id) }, sets: sets,
                                                     listed: flow?.result?.allItems ?? [])
            return open + copies.map { ($0, SmartCareSelection.heldBackReason) }
        }
        // Sidebar badge: what the last run found that's still listed (it drops after a clean).
        flow.onResultChange = { [weak self] result in
            self?.host?.moduleBadges[.smartCare] = BadgeText.bytes(result.totalSize)
        }
        return flow
    }

    var enabledParts: [SmartCarePart] {
        let parts = host?.settings.smartCareParts ?? settingsStore.settings.smartCareParts
        return SmartCarePart.allCases.filter(parts.contains)
    }

    /// Runs the enabled parts together. Called by the flow, so `flow.startScan()` (Scan button,
    /// menu bar) is the only entry point.
    private func run(_ progress: ScanProgress) async -> ModuleResult {
        let settings = settingsStore.settings
        let orchestrator = SmartCareOrchestrator(parts: settings.smartCareParts, ignore: settings.ignoreRules,
                                                 sources: sources)
        let id = UUID()
        runID = id
        scannedParts = orchestrator.enabledParts
        partStates = Dictionary(uniqueKeysWithValues: scannedParts.map { ($0, .waiting) })
        let report = await orchestrator.scan(progress: progress) { [weak self] event in
            Task { @MainActor in self?.apply(event, run: id) }
        }
        if !report.result.wasCancelled && id == runID {
            for summary in report.summaries { partStates[summary.part] = .done(summary) }
            self.report = report
            host?.updateSettings { $0.lastSmartCare = report.result.finishedAt }
        }
        return report.result
    }

    private func apply(_ event: SmartCareEvent, run: UUID) {
        guard run == runID else { return }
        switch event {
        case .started(let part):
            // Events hop to the main actor separately; never step back from done.
            if case .done = partStates[part] { return }
            partStates[part] = .scanning
        case .finished(let summary):
            partStates[summary.part] = .done(summary)
        }
    }

    func state(_ part: SmartCarePart) -> PartState { partStates[part] ?? .waiting }

    /// Pro scheduler: the same read-only orchestration without replacing anything the user is reviewing.
    func automationScan() async -> SmartCareReport {
        let settings = settingsStore.settings
        return await SmartCareOrchestrator(parts: settings.smartCareParts, ignore: settings.ignoreRules,
                                           sources: sources).scan(progress: ScanProgress())
    }

    // MARK: Results helpers

    /// Parts that couldn't read everything without Full Disk Access.
    var partsNeedingAccess: [SmartCarePart] { report?.partsNeedingAccess ?? [] }

    func summary(_ part: SmartCarePart) -> SmartCarePartSummary? { report?.summary(part) }

    func group(_ part: SmartCarePart) -> CategoryGroup? {
        flow.result?.groups.first { $0.id == part.group.id }
    }

    // MARK: Navigation (user clicks only)

    /// Privacy insight → Protection's privacy list (its own read-only scan starts if it hasn't run).
    func openProtection() {
        guard let host, let protection = host.protection else { return }
        protection.section = .privacy
        if protection.phase == .landing { protection.scan() }
        host.navigate(to: .module(.protection))
    }

    /// Startup insight → Performance's background items.
    func openPerformance() {
        guard let host, let performance = host.performance else { return }
        performance.section = .backgroundItems
        if performance.phase == .landing { performance.scan() }
        host.navigate(to: .module(.performance))
    }

    func openFullDiskAccess() { host?.openFullDiskAccessSettings() }

#if HOUSEKEEPER_DEV
    // MARK: Screenshots (development builds only)

    /// Runs a real scan, then shows the scanning screen mid-way (for screenshots only).
    func previewScanning() async {
        flow.startScan()
        _ = await Autopilot.waitUntil({ self.flow.phase == .results })
        let parts = scannedParts
        for (index, part) in parts.enumerated() {
            if index == 2 || index == 3 { partStates[part] = .scanning }
            if index >= 4 { partStates[part] = .waiting }
        }
        flow.previewScanning(path: roots.home("Library/Caches/com.marble.browser/Cache_Data/f_000001").path, items: 31_408)
    }
#endif
}

extension SmartCarePart {
    /// The part's colour: the accent of the module it borrows its scan from.
    var accent: Color { ModuleStyle.of(module).accent }
    var symbol: String { group.symbol }

    /// One line for Settings › Scanning.
    var explanation: String {
        switch self {
        case .cleanup: "Caches, logs, broken preferences and other junk that's safe to remove."
        case .duplicates: "Exact copies of files in your home folder. One copy of every set always stays."
        case .leftovers: "Files of apps you've removed, and installers in Downloads you no longer need."
        case .privacy: "Counts browser history, cookies and other traces. You clear them in Protection."
        case .startup: "Flags unsigned or broken background items. You review them in Performance."
        }
    }
}
