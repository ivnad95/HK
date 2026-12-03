import AppKit
import HousekeepingCore
import SwiftUI

/// State for the Applications module (SPEC §2.5): uninstaller, updates, leftovers and the
/// "offer to remove leftovers when an app is moved to the Trash" integration.
@MainActor @Observable
final class ApplicationsModel {
    enum Phase: Equatable { case landing, scanning, ready }
    enum Tab: String, CaseIterable, Identifiable {
        case uninstaller = "Uninstaller", updates = "Updates", leftovers = "Leftovers"
        var id: String { rawValue }
    }

    let roots: Roots
    let trash: TrashService
    let history: HistoryStore
    let commands: any CommandRunning
    /// The app shell, for switching modules and collapsing the sidebar. Set at registration.
    @ObservationIgnored weak var host: AppModel?

    var phase: Phase = .landing
    var tab: Tab = .uninstaller {
        didSet { updateSidebar() }
    }
    var scanPath = ""
    let uninstaller: UninstallerModel
    let updates: UpdatesModel
    /// Leftovers + unused installers use the standard scan → results → review → Trash flow.
    let leftovers: ModuleFlow
    @ObservationIgnored private(set) var trashOffer: TrashOfferController!

    init(roots: Roots, trash: TrashService, history: HistoryStore, commands: any CommandRunning,
         settings: SettingsStore) {
        self.roots = roots
        self.trash = trash
        self.history = history
        self.commands = commands
        uninstaller = UninstallerModel(roots: roots, trash: trash, history: history, commands: commands)
        updates = UpdatesModel(roots: roots, commands: commands)
        let overridden = roots.isOverridden
        leftovers = ModuleFlow(module: .applications, trash: trash, history: history) { progress in
            // Launch Services knows apps outside the standard folders; fixtures must not see the real Mac.
            await LeftoversScanner(roots: roots, runner: commands, ignore: settings.settings.ignoreRules,
                                   isInstalledElsewhere: { overridden ? false : LaunchServicesLookup.isInstalled(bundleID: $0) })
                .scan(progress: progress)
        }
        trashOffer = TrashOfferController(model: self)
        // Sidebar badge (design v2): how many updates the last check found; hidden before a check and when none.
        // A count, not the leftovers' size: "Applications" plus a size badge is wider than the sidebar row.
        updates.onReport = { [weak self] report in
            self?.host?.moduleBadges[.applications] = BadgeText.count(report.updates.count)
        }
    }

    /// One click lists the apps (≤ 3 s budget) and scans for leftovers alongside.
    func startScan() {
        phase = .scanning
        scanPath = ""
        let roots = roots
        let progress = ScanProgress()
        Task {
            let poller = Task { @MainActor in
                while !Task.isCancelled {
                    scanPath = progress.currentPath
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            let listing = await runBlocking { AppLister(roots: roots).list(progress: progress) }
            poller.cancel()
            uninstaller.load(listing)
            phase = .ready
            updateSidebar()
            if leftovers.phase == .landing { leftovers.startScan() }
        }
    }

    func select(_ tab: Tab) { self.tab = tab }

    /// Shows a reviewable result in the Leftovers tab (used by the Trash offer).
    func reviewLeftovers(_ result: ModuleResult) {
        if phase == .landing { startScan() } // never a second listing (M22 D22)
        leftovers.startOver() // stops a Leftovers scan that would replace this result when it ends
        leftovers.show(result)
        leftovers.review()
        tab = .leftovers
        host?.navigate(to: .module(.applications))
    }

    /// Shortcuts "Uninstall App" and Finder's "Uninstall with Housekeeper" (M8): show the apps at
    /// these paths selected, on their own, with their files listed. Never acts and doesn't open the
    /// confirmation either: the user clicks Uninstall, then confirms. Returns the selected apps
    /// (empty when none can be uninstalled), or nil while another uninstall is underway.
    func prepareUninstall(paths: [String]) async -> [AppRecord]? {
        host?.navigate(to: .module(.applications))
        if phase != .ready {
            if phase == .landing { startScan() }
            while phase != .ready { try? await Task.sleep(for: .milliseconds(100)) }
        }
        tab = .uninstaller
        guard uninstaller.step == .list, uninstaller.pendingPlans == nil else { return nil }
        let wanted = Set(paths.map { PathUtils.realPath($0) ?? $0 })
        let apps = uninstaller.apps.filter { $0.canUninstall && wanted.contains(PathUtils.realPath($0.url.path) ?? $0.url.path) }
        guard !apps.isEmpty else { return [] }
        uninstaller.selection = Set(apps.map(\.id))
        uninstaller.search = ""
        uninstaller.facet = .selected
        for app in apps where !uninstaller.expanded.contains(app.id) { uninstaller.toggleExpanded(app) }
        return apps
    }

    /// The tabs are review screens, so the sidebar collapses to icons on all of them (switching tabs doesn't jump).
    func updateSidebar() {
        guard let host else { return }
        if phase == .ready {
            host.collapsedSidebarModules.insert(.applications)
        } else {
            host.collapsedSidebarModules.remove(.applications)
        }
    }
}

/// Quits apps the way their Quit menu item does. Only called from the user's Uninstall click.
@MainActor
enum AppTerminator {
    static func runningInstances(of app: AppRecord) -> [NSRunningApplication] {
        let target = PathUtils.realPath(app.url.path) ?? app.url.path
        return NSWorkspace.shared.runningApplications.filter { running in
            guard let url = running.bundleURL else { return false }
            return (PathUtils.realPath(url.path) ?? url.path) == target
        }
    }

    /// Real paths of every running app's bundle, resolved once.
    static func runningBundlePaths() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL.map { PathUtils.realPath($0.path) ?? $0.path } })
    }

    /// Asks each running app to quit and waits. Returns the names of apps that are still running
    /// (for example, an unsaved document is waiting for an answer). Never force-quits.
    static func quit(_ apps: [AppRecord], timeout: Duration = .seconds(10)) async -> [String] {
        let running = apps.flatMap { app in runningInstances(of: app).map { (app.name, $0) } }
        guard !running.isEmpty else { return [] }
        for (_, instance) in running { instance.terminate() }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline, running.contains(where: { !$0.1.isTerminated }) {
            try? await Task.sleep(for: .milliseconds(200))
        }
        return Array(Set(running.filter { !$0.1.isTerminated }.map(\.0))).sorted()
    }
}
