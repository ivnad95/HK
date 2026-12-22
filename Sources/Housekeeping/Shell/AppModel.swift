import AppKit
import HousekeepingCore
import SwiftUI

/// App-wide state and services. Every root-relative path comes from `roots` (HK_ROOT in development).
@MainActor @Observable
final class AppModel {
    let roots: Roots
    let trash: TrashService
    /// M19: what My Clutter and Smart Care learnt about unchanged files (loaded on first use, saved after scans).
    let contentMemo: ContentMemo
    let settingsStore: SettingsStore
    let history: HistoryStore
    /// The only way the app runs external commands (mutating ones only on a user click).
    let commands: any CommandRunning
    var settings: AppSettings
    var selectedModule: ModuleID = .cleanup {
        didSet {
            showingHome = false
            showingUtilities = false
            // The visible module is mounted before its tree appears, so `RootView` always has a live view to show.
            touchMountedModule(selectedModule)
        }
    }

    func navigate(to destination: ShellDestination) {
        // Record the screen actually on view: a move made straight through `showModule`/`showSettings`
        // is still the step Back returns to.
        if destination != currentDestination, !replayingBack { backStack.append(currentDestination) }
        switch destination {
        case .home:
            showHome()
        case .module(let id):
            showModule(id)
        case .utilities:
            showUtilities()
        case .history:
            showingHome = false
            showingSettings = false
            showingUtilities = false
            showingHistory = true
        case .settings:
            showSettings()
        }
    }
    /// Modules whose tree has appeared this session: coming back to one skips the entrance springs (M26 D7).
    @ObservationIgnored var seenModules: Set<ModuleID> = []
    /// Most-recently-used trees kept mounted so a return preserves scroll and focus. The selected module is always last.
    @ObservationIgnored private(set) var mountedModules: [ModuleID] = []
    private static let mountedModuleLimit = 3

    func touchMountedModule(_ module: ModuleID) {
        mountedModules.removeAll { $0 == module }
        mountedModules.append(module)
        if mountedModules.count > Self.mountedModuleLimit {
            mountedModules.removeFirst(mountedModules.count - Self.mountedModuleLimit)
        }
    }

    private(set) var backStack: [ShellDestination] = []
    @ObservationIgnored private var replayingBack = false
    var canGoBack: Bool { !backStack.isEmpty }

    private var currentDestination: ShellDestination {
        if showingHome { return .home }
        if showingUtilities { return .utilities }
        if showingHistory { return .history }
        if showingSettings { return .settings }
        return .module(selectedModule)
    }

    func goBack() {
        guard let destination = backStack.popLast() else { return }
        replayingBack = true
        defer { replayingBack = false }
        navigate(to: destination)
    }
    private(set) var flows: [ModuleID: ModuleFlow] = [:]
    /// Modules whose own views ask for the icon-only sidebar (e.g. while reviewing).
    var collapsedSidebarModules: Set<ModuleID> = []

    // M2 state:
    var spaceLens: SpaceLensModel?

    // M3 state:
    private(set) var clutter: ClutterModel?

    // M4 state:
    private(set) var applications: ApplicationsModel?

    // M5 state:
    var performance: PerformanceModel?
    var protection: ProtectionModel?

    // M6 Smart Care state:
    private(set) var smartCare: SmartCareModel?

    // M6 companion state (menu bar, notifications):
    private(set) var companion: CompanionModel?

    // M8 helper state:
    /// Settings › General › Helper: status, Install/Uninstall (click only), and the route `trash.helper` uses.
    private(set) var helper: HelperModel?

    // M8 integrations state (Shortcuts, Finder Services):
    private(set) var integrations: IntegrationRouter?

    // M8 updates state:
    /// Update checks for Housekeeper itself (link out only).
    private(set) var releaseUpdates: ReleaseUpdatesModel?
    var availableUpdate: ReleaseInfo?
    var showingUpdateSheet = false
    @ObservationIgnored private var announcedUpdateVersion: String?

    // M6 history state:
    /// Home is the launch workspace until the user navigates elsewhere.
    var showingHome = true {
        didSet { if showingHome { showingUtilities = false; showingHistory = false; showingSettings = false } }
    }
    /// Shows the History screen in place of the selected module.
    var showingHistory = false {
        didSet { if showingHistory { showingHome = false; showingUtilities = false } }
    }
    /// M23: Settings is a page in this window (one body), not a second window. `settingsTab` is the tab it opens on.
    var showingSettings = false {
        didSet { if showingSettings { showingHome = false; showingUtilities = false } }
    }
    /// Utilities is a main-window workspace, not a scan module.
    var showingUtilities = false {
        didSet { if showingUtilities { showingHome = false } }
    }

    func showHome() {
        showingHistory = false
        showingSettings = false
        showingUtilities = false
        showingHome = true
    }

    func showUtilities() {
        showingHome = false
        showingHistory = false
        showingSettings = false
        showingUtilities = true
    }
    /// M24: the sidebar's Empty Trash confirm sheet (on the model so the screenshot autopilot can open it).
    var showingEmptyTrash = false
    /// M25: what the app is doing right now, for the sidebar ring. Nil while idle.
    enum Activity { case scanning, cleaning, emptying }
    var activity: Activity? {
        if diskSpace.emptying { return .emptying }
        let phases = flows.values.map(\.phase)
        if phases.contains(.acting) || spaceLens?.phase == .acting { return .cleaning }
        if phases.contains(.scanning) || spaceLens?.phase == .scanning || applications?.phase == .scanning
            || performance?.phase == .scanning || protection?.phase == .scanning { return .scanning }
        return nil
    }
    var settingsTab = "general"
    /// True once the user has moved focus with Tab or an arrow key (M23): until then the sidebar hides the focus
    /// ring that Full Keyboard Access puts on the first row, and the Settings page clears the auto-focused switch.
    var keyboardNavigated = false

    /// Shows Settings in the main window, on `tab` when given ("general", "scanning", "notifications", "menu", "ignore").
    func showSettings(_ tab: String? = nil) {
        if let tab { settingsTab = tab }
        showingHome = false
        showingHistory = false
        showingUtilities = false
        showingSettings = true
    }

    func showModule(_ module: ModuleID) {
        showingHome = false
        showingHistory = false
        showingSettings = false
        showingUtilities = false
        selectedModule = module
    }
    private(set) var historyScreen: HistoryModel?

    // M7 shell state:
    /// Full Disk Access check and its dismissible reminder.
    let access: AccessOnboarding
    private(set) var showsProDiscovery = false

    func refreshProDiscovery() {
        showsProDiscovery = access.store.state.proDiscovery == .available
    }

    private func recordScanForProDiscovery() {
        if access.store.state.proDiscovery == nil {
            access.store.update { $0.recordFirstScanForProDiscovery() }
        }
        refreshProDiscovery()
    }

    func dismissProDiscovery() {
        access.store.update { $0.dismissProDiscovery() }
        refreshProDiscovery()
    }

    // M12 shell state:
    /// Each module's last result as a short text ("2.1 GB", "3"), shown as a badge on its sidebar row.
    /// Modules set their own entry; nil or missing hides the badge.
    var moduleBadges: [ModuleID: String] = [:]

    // M14D disk space state:
    /// The startup disk's free space and the Trash total, shared by the sidebar ring, the menu-bar disk card, Space
    /// Lens's disk bar and the clean summaries: one monitor, refreshed on events and every 30 s while one is visible.
    let diskSpace = DiskSpaceModel()

    init(roots: Roots = .fromEnvironment(), commands: any CommandRunning = ProcessCommandRunner()) {
        self.roots = roots
        self.commands = commands
        trash = TrashService(roots: roots)
        contentMemo = ContentMemo(roots: roots)
        settingsStore = SettingsStore(roots: roots)
        history = HistoryStore(roots: roots)
        settings = settingsStore.settings
        access = AccessOnboarding(roots: roots)
        let store = settingsStore
        flows[.cleanup] = ModuleFlow(module: .cleanup, trash: trash, history: history) { progress in
            await CleanupScanner(roots: roots, ignore: store.settings.ignoreRules).scan(progress: progress)
        }
        registerModules()
    }

    /// Per-module registration. Each milestone adds its setup inside its own block;
    /// keep the blank lines so parallel edits merge cleanly.
    private func registerModules() {
        // M14D (disk space; first, because the menu-bar companion reads it):
        diskSpace.start(roots: roots)

        // M2 (Space Lens):
        spaceLens = SpaceLensModel(roots: roots, trash: trash, history: history)

        // M3 (My Clutter):
        let clutter = ClutterModel(roots: roots, settingsStore: settingsStore, memo: contentMemo)
        flows[.myClutter] = clutter.makeFlow(trash: trash, history: history)
        self.clutter = clutter

        // M4 (Applications):
        let applicationsModel = ApplicationsModel(roots: roots, trash: trash, history: history, commands: commands,
                                                  settings: settingsStore)
        applicationsModel.host = self
        applications = applicationsModel
        flows[.applications] = applicationsModel.leftovers
        applicationsModel.trashOffer.apply(enabled: settings.offerLeftoversOnTrash)

        // M5 (Performance + Protection):
        let m5Ignore = { [settingsStore] in settingsStore.settings.ignoreRules }
        performance = PerformanceModel(roots: roots, commands: commands, trash: trash, history: history, ignoreRules: m5Ignore)
        protection = ProtectionModel(roots: roots, commands: commands, trash: trash, history: history, ignoreRules: m5Ignore)

        // M6 Smart Care:
        let smartCareModel = SmartCareModel(roots: roots, trash: trash, history: history, commands: commands,
                                            settings: settingsStore, memo: contentMemo)
        smartCareModel.host = self
        flows[.smartCare] = smartCareModel.flow
        smartCare = smartCareModel

        // M6 companion (menu bar, notifications):
        let companion = CompanionModel(host: self)
        self.companion = companion
        companion.start()

        // M6 history:

        // M8 helper:
#if !APP_STORE
        let helperModel = HelperModel(roots: roots, route: trash.helper)
        helper = helperModel
#endif
        // Cleanup again, now knowing about the helper: while it's on, system caches and logs can be moved
        // (risk review, never preselected). Replaces the flow registered in init before any view uses it.
        let cleanupRoots = roots
        let cleanupStore = settingsStore
        let route = trash.helper
        flows[.cleanup] = ModuleFlow(module: .cleanup, trash: trash, history: history) { progress in
            // M18: the same options as Smart Care and the menu bar; slow categories fill in after 3 s.
            let options = await CleanupScanSetup.options(roots: cleanupRoots, helper: route,
                                                         settings: cleanupStore.settings.cleanup)
            return await CleanupScanner(roots: cleanupRoots, ignore: cleanupStore.settings.ignoreRules, options: options)
                .scan(progress: progress, partialAfter: .seconds(3))
        }
        flows[.cleanup]?.holdBack = { [weak self] items in
            let flow = self?.flows[.cleanup]
            return CleanupScanSetup.heldBack(items, work: flow?.pendingWork ?? WorkSignals(),
                                             open: flow?.pendingOpen ?? OpenFileSet())
        }

        // M8 integrations:
        let integrations = IntegrationRouter(host: self)
        self.integrations = integrations
        integrations.start()

        // M8 updates:
#if !APP_STORE
        let releaseUpdates = ReleaseUpdatesModel(roots: roots, host: self)
        self.releaseUpdates = releaseUpdates
        releaseUpdates.startSchedule()

        companion.notifications.onUpdateAction = { [weak self] _ in
            self?.showingUpdateSheet = true
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
#endif

        for flow in flows.values {
            flow.onScanCompleted = { [weak self] in self?.recordScanForProDiscovery() }
        }

        historyScreen = HistoryModel(trash: trash, history: history)
        FeedbackSound.isEnabled = { [weak self] in self?.settings.playSounds ?? false }
        // M12 shell (sidebar badges): Cleanup shows what its last scan found that's still listed.
        flows[.cleanup]?.onResultChange = { [weak self] result in
            self?.moduleBadges[.cleanup] = BadgeText.bytes(result.totalSize)
        }
    }

    func flow(_ module: ModuleID) -> ModuleFlow? { flows[module] }

    /// M26: what can wait until the first window is on screen (RootView's `.task`). The JSON stores decode their
    /// files on a background thread (the ledger also `lstat`s each entry), so nothing reads them before first paint,
    /// and the Services / App Shortcuts refresh runs only when this build or its location changed.
    @ObservationIgnored private var warmedUp = false
    func warmUpAfterFirstPaint() {
        guard !warmedUp else { return }
        warmedUp = true
        let ledger = trash.ledger, history = history, maintenance = performance?.store
        let onboarding = access.store, alerts = companion?.alertStore
        Task.detached(priority: .utility) {
            ledger.preload()
            history.preload()
            maintenance?.preload()
            onboarding.preload()
            alerts?.preload()
            await MainActor.run { self.storesWarmedUp = true }
        }
        Task { await releaseUpdates?.adoptCachedRecord() }
        integrations?.scheduleSystemRegistrations()
    }

    /// M11: the user collapsed the sidebar with its button. Lasts for this session; expanding is what's saved
    /// (`settings.keepSidebarExpanded`).
    var sidebarCollapsedByUser = false

    /// The sidebar collapses to icons while reviewing, unless the user keeps it expanded; and wherever the user
    /// collapsed it.
    var isSidebarCollapsed: Bool {
        settings.isSidebarCollapsed(screenWantsRoom: sidebarScreenWantsRoom, collapsedByUser: sidebarCollapsedByUser)
    }

    /// The visible screen is a review (or another screen that asked for the icon-only sidebar). History isn't,
    /// even while the module behind it is reviewing.
    var sidebarScreenWantsRoom: Bool {
        guard !showingHome, !showingUtilities, !showingHistory, !showingSettings else { return false }
        return flows[selectedModule]?.phase == .review
            || (selectedModule == .spaceLens && spaceLens?.phase == .map)
            || collapsedSidebarModules.contains(selectedModule)
    }

    /// The sidebar's chevron button: expanded keeps the labels on every screen (saved); collapsed shows icons only.
    func setSidebarExpanded(_ expanded: Bool) {
        sidebarCollapsedByUser = !expanded
        if settings.keepSidebarExpanded != expanded { updateSettings { $0.keepSidebarExpanded = expanded } }
    }

    func updateSettings(_ change: (inout AppSettings) -> Void) {
        settingsStore.update(change)
        settings = settingsStore.settings
    }

    func addIgnoreRule(_ rule: IgnoreRule) {
        guard !settings.ignoreRules.contains(rule) else { return }
        updateSettings { $0.ignoreRules.append(rule) }
        flows[rule.module]?.drop { rule.matches(module: rule.module, path: $0.url.path, ownerBundleID: $0.ownerBundleID) }
    }

    /// Errors from persisted stores, shown as a banner rather than swallowed.
    /// M26: the stores are read after first paint; this flag re-runs readers once they are.
    var storesWarmedUp = false

    var storageProblems: [String] {
        _ = storesWarmedUp
        return [trash.ledger.lastError, settingsStore.lastError, history.lastError, access.storageError,
         companion?.alertStore.lastError].compactMap { $0 }
    }

    /// True while the visible screen is a module's landing page (the Full Disk Access card shows
    /// there; other screens get the slim banner).
    var isShowingLandingPage: Bool {
        if showingHome { return true }
        guard !showingUtilities, !showingHistory, !showingSettings else { return false }
        return canStartScan(selectedModule)
    }

    func canStartScan(_ module: ModuleID) -> Bool {
        switch module {
        case .cleanup, .myClutter, .smartCare: return flows[module]?.phase == .landing
        case .spaceLens: return spaceLens?.phase == .landing
        case .applications: return applications?.phase == .landing
        case .performance: return performance?.phase == .landing
        case .protection: return protection?.phase == .landing
        }
    }

    /// Recheck when the menu action fires so an active review cannot be replaced.
    func startDockScan(_ module: ModuleID) {
        guard canStartScan(module) else { return }
        showModule(module)
        switch module {
        case .cleanup, .myClutter, .smartCare: flows[module]?.startScan()
        case .applications: applications?.startScan()
        case .spaceLens: spaceLens?.startScan()
        case .performance: performance?.scan()
        case .protection: protection?.scan()
        }
    }

    // MARK: System integration (user-initiated only)

    static let fullDiskAccessURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    func openFullDiskAccessSettings() { NSWorkspace.shared.open(Self.fullDiskAccessURL) }

    /// The real Trash (where `trashItem` puts things), even when HK_ROOT is set.
    func openTrash() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
    }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func handleUpdateAvailable(_ release: ReleaseInfo) {
        availableUpdate = release
        if announcedUpdateVersion != release.version {
            announcedUpdateVersion = release.version
            companion?.notifications.postUpdateNotification(version: release.version, notes: release.notes)
        }
    }
}
