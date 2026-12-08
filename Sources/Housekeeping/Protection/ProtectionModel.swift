import AppKit
import HousekeepingCore
import os
import SwiftUI

/// State of the Protection module. Removal goes through `PrivacyCleaner` → `TrashService`;
/// commands (Wi-Fi removal, `tccutil reset`) and quitting browsers happen only on a click.
@MainActor @Observable
final class ProtectionModel {
    enum Phase { case landing, scanning, results }
    enum Section: String, CaseIterable { case privacy, recent, wifi, permissions }

    struct Message: Equatable {
        let text: String
        let isError: Bool
    }

    private let log = Logger(subsystem: "app.housekeeping", category: "protection")
    let roots: Roots
    let reader: any CommandRunning
    let changer: SystemChanger
    let trash: TrashService
    let history: HistoryStore
    let ignoreRules: () -> [IgnoreRule]

    var phase: Phase = .landing
    var section: Section = .privacy
    var currentPath = ""
    var report: ProtectionReport? {
        didSet { onBadgeChange?(badge); if let report { onReport?(report) } }
    }
    /// Design v2 sidebar badge: set by the root view to write `AppModel.moduleBadges[.protection]`.
    @ObservationIgnored var onReport: ((ProtectionReport) -> Void)?
    @ObservationIgnored var onBadgeChange: ((String?) -> Void)? {
        didSet { onBadgeChange?(badge) }
    }
    var selectedTraces: Set<String> = []
    var selectedRecent: Set<RecentListKind> = []
    var selectedWiFi: Set<String> = []
    var running: Set<BrowserID> = []
    var skipping: Set<BrowserID> = []
    var quitting: Set<BrowserID> = []
    var pendingTrash: PrivacyCleaner.Plan?
    var pendingWiFi: [WiFiNetwork]?
    var pendingRevoke: PermissionGrant?
    /// A new message or a dismissal drops the Undo, so it never sits next to another action's text (M22 D4).
    var message: Message? {
        didSet {
            lastBatch = nil
            if let message { Announce.post(message.text) } // removal, revoke and Undo results (M22 VO-1)
            if message?.isError == true { errorCount += 1 }
        }
    }
    var lastBatch: TrashOutcome?
    var revokeOutcomes: [String: StepOutcome] = [:]
    var wifiOutcome: StepOutcome?
    /// What's running right now (M25): its button shows a spinner and the others wait. Cleared however it ends.
    enum Work: Hashable { case trash, undo, wifi, revoke(String) }
    var working: Set<Work> = []
    var isWorking: Bool { !working.isEmpty }
    /// Counts every error message, so the banner shakes once per new one (M25).
    private(set) var errorCount = 0
    /// Failed command outcomes per action, so its row shakes once per new failure (M25).
    private(set) var stepFailures: [Work: Int] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(roots: Roots, commands: any CommandRunning, trash: TrashService, history: HistoryStore,
         ignoreRules: @escaping () -> [IgnoreRule]) {
        self.roots = roots
        reader = roots.readOnlyRunner(commands)
        changer = SystemChanger(runner: commands, roots: roots, helper: trash.helper) // M8: helper when on
        self.trash = trash
        self.history = history
        self.ignoreRules = ignoreRules
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunning() }
            })
        }
    }

    // MARK: Scan (read-only)

    func scan() {
        phase = .scanning
        currentPath = roots.home("Library/Safari").path
        refreshRunning()
        let scanner = ProtectionScanner(roots: roots, runner: reader, ignore: ignoreRules())
        Task {
            report = await scanner.scan()
            let validTraces = Set(report?.traces.filter(\.canSelect).map(\.id) ?? [])
            selectedTraces.formIntersection(validTraces)
            selectedRecent = selectedRecent.filter { kind in report?.recentItems.lists.first { $0.kind == kind }?.canSelect ?? false }
            selectedWiFi.formIntersection(Set(report?.wifi.networks.map(\.ssid) ?? []))
            phase = .results
            Announce.post("Scan finished")
        }
    }

    func refreshRunning() {
        running = BrowserCatalog.running(in: LiveApps.bundleIDs)
        if pendingTrash != nil { pendingTrash = currentPlan() }
    }

    // MARK: Selection

    func toggle(_ trace: PrivacyTrace) {
        guard trace.canSelect else { return }
        if selectedTraces.contains(trace.id) { selectedTraces.remove(trace.id) } else { selectedTraces.insert(trace.id) }
    }

    func toggle(_ list: RecentList) {
        guard list.canSelect else { return }
        if selectedRecent.contains(list.kind) { selectedRecent.remove(list.kind) } else { selectedRecent.insert(list.kind) }
    }

    func toggle(_ network: WiFiNetwork) {
        if selectedWiFi.contains(network.ssid) { selectedWiFi.remove(network.ssid) } else { selectedWiFi.insert(network.ssid) }
    }

    /// The sidebar badge: privacy traces and recent-items lists the last check found that can go to the Trash
    /// (nil before a check, and when there are none).
    var badge: String? {
        guard let report else { return nil }
        return BadgeText.count(report.traces.filter(\.canSelect).count + report.recentItems.lists.filter(\.canSelect).count)
    }

    var selectionCount: Int { selectedTraces.count + selectedRecent.count }
    var selectionBytes: Int64 {
        (report?.traces.filter { selectedTraces.contains($0.id) }.reduce(0) { $0 + $1.bytes } ?? 0)
            + (report?.recentItems.lists.filter { selectedRecent.contains($0.kind) }.reduce(0) { $0 + $1.bytes } ?? 0)
    }

    func currentPlan() -> PrivacyCleaner.Plan {
        PrivacyCleaner.plan(traces: report?.traces.filter { selectedTraces.contains($0.id) } ?? [],
                            recent: report?.recentItems.lists.filter { selectedRecent.contains($0.kind) } ?? [],
                            runningBundleIDs: LiveApps.bundleIDs, skipping: skipping)
    }

    // MARK: Privacy removal

    func requestTrash() {
        skipping = []
        running = BrowserCatalog.running(in: LiveApps.bundleIDs)
        pendingTrash = currentPlan()
    }

    /// Quits a browser on the user's click (it may ask to save open tabs), then re-plans.
    func quit(_ browser: BrowserID) {
        let ids = BrowserCatalog.info(browser).bundleIDs
        let apps = NSWorkspace.shared.runningApplications.filter { ids.contains($0.bundleIdentifier ?? "") }
        quitting.insert(browser)
        log.notice("quitting \(browser.rawValue, privacy: .public) on user click")
        for app in apps { app.terminate() }
        Task {
            for _ in 0..<50 where !apps.allSatisfy(\.isTerminated) { try? await Task.sleep(for: .milliseconds(200)) }
            quitting.remove(browser)
            refreshRunning()
            if running.contains(browser) {
                message = Message(text: "\(BrowserCatalog.info(browser).name) is still open. Quit it yourself, or skip it.", isError: true)
            }
        }
    }

    func skip(_ browser: BrowserID) {
        skipping.insert(browser)
        pendingTrash = currentPlan()
    }

    func confirmTrash(_ confirmation: UserConfirmation) {
        guard let plan = pendingTrash else { return }
        pendingTrash = nil
        let trash = trash
        let running = LiveApps.bundleIDs
        working.insert(.trash)
        Task {
            let (outcome, blocked) = await Task.detached {
                PrivacyCleaner.moveToTrash(plan, trash: trash, confirmed: confirmation, runningBundleIDs: running)
            }.value
            history.append(HistoryEntry(module: .protection, action: "Moved privacy traces to Trash",
                                        count: outcome.moved.count, bytes: outcome.bytesFreed, batch: outcome.batch))
            var text = "Moved \(Format.items(outcome.moved.count)) (\(Format.bytes(outcome.bytesFreed))) to the \(TrashWording.name)."
            if !blocked.isEmpty { text += " Skipped open browsers: " + blocked.keys.map { BrowserCatalog.info($0).name }.joined(separator: ", ") + "." }
            if let failure = outcome.failures.first { text += " \(outcome.failures.count) couldn't be moved: \(failure.reason)" }
            message = Message(text: text, isError: outcome.moved.isEmpty)
            lastBatch = outcome.moved.isEmpty ? nil : outcome
            selectedTraces.removeAll()
            selectedRecent.removeAll()
            await rescan()
            working.remove(.trash)
        }
    }

    func undo() {
        guard let batch = lastBatch else { return }
        lastBatch = nil
        let trash = trash
        working.insert(.undo)
        Task {
            let undo = await Task.detached { trash.undo(batch: batch.batch) }.value
            history.append(HistoryEntry(module: .protection, action: "Put back from Trash",
                                        count: undo.restored.count, bytes: undo.restored.reduce(0) { $0 + $1.bytes },
                                        restoredBatch: batch.batch))
            let title = ResultWording.putBackTitle(restored: undo.restored.count)
            let reason = undo.failures.first.map { $0.reason.hasSuffix(".") ? $0.reason : $0.reason + "." } ?? ""
            message = Message(text: undo.failures.isEmpty
                              ? (undo.restored.isEmpty ? ResultWording.putBackDetail(restored: 0, failed: 0) : title + ".")
                              : "\(title); \(Format.items(undo.failures.count)) couldn't be: \(reason) "
                                + "Anything still in the \(TrashWording.name) stays there, so you can drag it back yourself.",
                              isError: !undo.failures.isEmpty || undo.restored.isEmpty)
            working.remove(.undo)
            await rescan()
        }
    }

    private func rescan() async {
        report = await ProtectionScanner(roots: roots, runner: reader, ignore: ignoreRules()).scan()
    }

    func openTrash() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
    }

    // MARK: Wi-Fi (administrator, on click)

    func requestWiFiRemoval() {
        pendingWiFi = report?.wifi.networks.filter { selectedWiFi.contains($0.ssid) }
    }

    var wifiRemovalStep: SystemStep? {
        guard let device = report?.wifi.device, let networks = pendingWiFi, !networks.isEmpty else { return nil }
        return WiFiScanner.removalStep(device: device, ssids: networks.map(\.ssid))
    }

    func confirmWiFiRemoval(_ confirmation: UserConfirmation) {
        guard let step = wifiRemovalStep, let networks = pendingWiFi else { return }
        pendingWiFi = nil
        working.insert(.wifi)
        Task {
            let outcome = await changer.perform(step, confirmed: confirmation)
            wifiOutcome = outcome
            noteFailure(outcome, of: .wifi)
            if outcome.isSuccess {
                history.append(HistoryEntry(module: .protection, action: "Removed saved Wi-Fi networks", count: networks.count, bytes: 0))
                selectedWiFi.removeAll()
                if case .succeeded = outcome { await rescan() }
            }
            working.remove(.wifi)
        }
    }

    private func noteFailure(_ outcome: StepOutcome, of work: Work) {
        if outcome.isFailure { stepFailures[work, default: 0] += 1 }
    }

    // MARK: App permissions (tccutil, on click)

    func confirmRevoke(_ confirmation: UserConfirmation) {
        guard let grant = pendingRevoke, let step = TCCReader.revokeStep(grant) else { return }
        pendingRevoke = nil
        working.insert(.revoke(grant.id))
        Task {
            let outcome = await changer.perform(step, confirmed: confirmation)
            revokeOutcomes[grant.id] = outcome
            noteFailure(outcome, of: .revoke(grant.id))
            if outcome.isSuccess {
                history.append(HistoryEntry(module: .protection, action: "Revoked \(grant.info.name)", count: 1, bytes: 0))
            }
            if case .succeeded = outcome { await rescan() }
            working.remove(.revoke(grant.id))
        }
    }

    func openPrivacySettings(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }
}
