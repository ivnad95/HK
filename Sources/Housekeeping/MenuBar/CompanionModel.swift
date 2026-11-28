import AppKit
import HousekeepingCore
import os
import SwiftUI

/// State of the menu-bar companion (SPEC §2.8): status readings, monitors, notifications, drives
/// and the Dock icon. Everything here is read-only except Eject, which runs only on a click.
@MainActor @Observable
final class CompanionModel {
    private(set) var status: CompanionStatus?
    private(set) var isRefreshing = false
    private(set) var ejecting: Set<String> = []
    private(set) var ejectErrors: [String: String] = [:]
    /// M25: failures per drive, counted only when a new error arrives, so a row shakes once per failure and not
    /// when a retry clears the old message.
    private(set) var ejectFailures: [String: Int] = [:]
    let notifications = NotificationPoster()
    let roots: Roots
    /// M11 live dashboard: network, memory and top apps, sampled only while the window is on screen.
    let live: CompanionLiveModel
    /// M11 in-window Clean (Cleanup's safe junk, with confirmation and Undo).
    let cleaner: CompanionCleaner
    /// M17: Free Up RAM, Quit Idle Apps and Flush DNS, each behind its own confirmation.
    let quickActions = CompanionQuickActions()
    /// True while the menu-bar window (or its screenshot preview) is on screen.
    private(set) var isPresented = false
    /// Counts opens, so the entrance (rolling numbers, rings) replays each time.
    private(set) var openCount = 0

    /// The SwiftUI action that opens the main window, captured from a companion view.
    @ObservationIgnored var openMainWindowAction: OpenWindowAction?
    @ObservationIgnored private weak var host: AppModel?

    var availableUpdate: ReleaseInfo? { host?.availableUpdate }
    @ObservationIgnored private let reader: CompanionStatusReader
    @ObservationIgnored let alertStore: CompanionAlertStore
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var memorySource: DispatchSourceMemoryPressure?
    /// A read asked for while one runs; it follows (merged) when that one is done.
    @ObservationIgnored private var queuedRead: DiskRead?
    /// M26 (P11): the external drives, listed on mount, unmount and rename events and on open; the 60 s timer reuses
    /// them (listing them went through DiskArbitration per volume on every tick before).
    @ObservationIgnored private var cachedDrives: [ExternalDrive]?
    /// The queued read lists the drives again (a mount event arrived while a read ran).
    @ObservationIgnored private var queuedDrives = false
    @ObservationIgnored private var authorizationCheckedAt: ContinuousClock.Instant?

    /// Status refresh period while monitoring (≥ 60 s; events refresh sooner).
    static let interval: Duration = .seconds(60)
    /// M26 (P11): the timer may fire this much late, so macOS can batch the wake-up with others.
    static let intervalTolerance: Duration = .seconds(10)
    /// M26 (P11): while macOS doesn't allow notifications, the authorization is asked again (one XPC call) this often
    /// from the timer, so a change in System Settings is seen within minutes even if Housekeeper is never activated
    /// (M22 D7). Opening the panel, activating the app and turning a notification on ask at once.
    static let authorizationRecheck: Duration = .seconds(600)
    nonisolated static let log = Logger(subsystem: "app.housekeeping", category: "companion")

    init(host: AppModel) {
        self.host = host
        roots = host.roots
        reader = CompanionStatusReader(roots: host.roots)
        alertStore = CompanionAlertStore(roots: host.roots)
#if HOUSEKEEPER_DEV
        live = CompanionLiveModel(isDevelopmentRoot: host.roots.isOverridden)
#else
        live = CompanionLiveModel()
#endif
        cleaner = CompanionCleaner(roots: host.roots, trash: host.trash, history: host.history,
                                   settingsStore: host.settingsStore)
        notifications.onOpen = { [weak self] alert in self?.open(alert) }
        cleaner.companion = self
        quickActions.companion = self
        live.onWindowGone = { [weak self] in self?.windowVisibilityChanged(false) }
    }

    /// The window opened or closed. Live sampling runs only while it's open.
    func windowVisibilityChanged(_ visible: Bool) {
        guard visible != isPresented else { return }
        isPresented = visible
        live.setVisible(visible)
        if visible {
            openCount += 1
            cleaner.windowOpened()
            if settings.menuBar.showQuickActions { quickActions.windowOpened(onCleanTab: live.vitals.tab == .clean) }
            Task { await popoverOpened() }
        }
    }

    /// Called from `AppModel.init`; the launch Dock policy is set by `HousekeepingApp.init`.
    func start() {
        quickActions.startWatchingActivity()
        updateMonitoring()
        observeSettings()
        observeDiskSpace()
        observeTab()
    }

    /// M26 (P14): the idle-app list is read when the Clean tab comes on screen, not on every open.
    private func observeTab() {
        withObservationTracking {
            _ = live.vitals.tab
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeTab()
                if self.isPresented, self.live.vitals.tab == .clean, self.settings.menuBar.showQuickActions {
                    self.quickActions.cleanTabShown()
                }
            }
        }
    }

    private var settings: AppSettings { host?.settings ?? AppSettings() }
    var hostModel: AppModel? { host }

    func markEjecting(_ id: String, _ isEjecting: Bool) {
        if isEjecting { ejecting.insert(id) } else { ejecting.remove(id) }
    }

    func setEjectError(_ message: String?, for id: String) {
        ejectErrors[id] = message
        if message != nil { ejectFailures[id, default: 0] += 1 }
    }

    /// Monitoring runs only while something uses it: the menu-bar icon or a notification.
    var needsMonitoring: Bool { CompanionPolicy.needsMonitoring(settings) }

    // MARK: Dock icon

    /// The Dock icon hides only while the menu-bar icon is shown, so Housekeeper always stays reachable.
    static func activationPolicy(for settings: AppSettings) -> NSApplication.ActivationPolicy {
        CompanionPolicy.showsDockIcon(settings) ? .regular : .accessory
    }

    private func applyDockIcon() {
        let policy = Self.activationPolicy(for: settings)
        let app = NSApplication.shared
        guard app.activationPolicy() != policy else { return }
        app.setActivationPolicy(policy)
        // Changing the policy can drop the app to the background; keep the window the user is in.
        app.activate()
    }

    // MARK: Settings

    private func observeSettings() {
        guard let host else { return }
        withObservationTracking {
            _ = host.settings
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.applyDockIcon()
                self?.updateMonitoring()
                self?.observeSettings()
            }
        }
    }

    /// Turns a notification on or off. Turning one on asks macOS for permission the first time.
    func setNotification(_ keyPath: WritableKeyPath<NotificationSettings, Bool>, _ isOn: Bool) {
        host?.updateSettings { $0.notifications[keyPath: keyPath] = isOn }
        guard isOn else { return }
        if keyPath == \.smartCareReminder { alertStore.update { $0.armReminder(now: Date()) } }
        Task {
            await notifications.requestIfNeeded()
            await refresh()
        }
    }

    // MARK: Monitoring

    private func updateMonitoring() {
        if needsMonitoring { startMonitoring() } else { stopMonitoring() }
    }

    private func startMonitoring() {
        guard timer == nil else { return }
        Self.log.notice("companion monitoring started")
        timer = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshAuthorizationIfDue()
                await self.refresh()
                try? await Task.sleep(for: Self.interval, tolerance: Self.intervalTolerance) // cancellation ends the loop
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refresh(remeasureTrash: false, drives: true) }
            })
        }
        workspaceObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                         object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refreshAuthorizationIfNeeded() }
        })
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in await self?.refresh(remeasureTrash: false) }
        }
        source.resume()
        memorySource = source
        // The shared disk monitor watches the Trash (and Housekeeper's own moves) for the notifications.
        host?.diskSpace.setBackgroundInterest(true, owner: "menu-bar notifications")
    }

    private func stopMonitoring() {
        guard timer != nil else { return }
        Self.log.notice("companion monitoring stopped")
        timer?.cancel()
        timer = nil
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers = []
        cachedDrives = nil
        memorySource?.cancel()
        memorySource = nil
        host?.diskSpace.setBackgroundInterest(false, owner: "menu-bar notifications")
    }

    /// The shared disk reading changed (its timer, the Trash watch, one of Housekeeper's own moves): take it over and
    /// let the notifications see it (Trash too large, low on space).
    private func observeDiskSpace() {
        guard let space = host?.diskSpace else { return }
        withObservationTracking {
            _ = space.snapshot
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeDiskSpace()
                await self.diskSpaceChanged()
            }
        }
    }

    private func diskSpaceChanged() async {
        guard timer != nil || isPresented, let status, let snapshot = host?.diskSpace.snapshot,
              status.disk != snapshot.disk || status.trash != snapshot.trash else { return }
        await read(.latest)
    }

    // MARK: Reading

    /// Reads the status. Disk and Trash come from the shared `DiskSpaceModel` (the same figures as the sidebar and
    /// Space Lens); memory and drives are read here, off the main thread. `remeasureTrash` walks the Trash again
    /// (the shared monitor also does when it couldn't watch it). Concurrent calls coalesce into one follow-up read.
    func refresh(remeasureTrash: Bool? = nil, drives: Bool = false) async {
        await read(.fresh(trash: remeasureTrash ?? false), drives: drives)
    }

    /// The popover was opened: show fresh numbers (the Trash is kept current by the shared watch), the drives listed again.
    func popoverOpened() async {
        await refreshAuthorizationIfNeeded()
        await refresh(drives: true)
    }

    /// Allowed in System Settings since the last look? Re-read, so due notices aren't dropped (M22 D7).
    private func refreshAuthorizationIfNeeded() async {
        guard notifications.authorization != .allowed else { return }
        authorizationCheckedAt = .now
        await notifications.refreshAuthorization()
    }

    private func refreshAuthorizationIfDue() async {
        if let last = authorizationCheckedAt, ContinuousClock.now - last < Self.authorizationRecheck { return }
        await refreshAuthorizationIfNeeded()
    }

    /// Where the disk and Trash figures of a read come from.
    private enum DiskRead {
        /// Ask the shared monitor to read now.
        case fresh(trash: Bool)
        /// Take its latest reading (it just changed).
        case latest

        func merged(with other: DiskRead?) -> DiskRead {
            switch (self, other) {
            case (.fresh(let lhs), .fresh(let rhs)?): .fresh(trash: lhs || rhs)
            case (.fresh, _): self
            case (.latest, let other?): other
            case (.latest, nil): .latest
            }
        }
    }

    /// `drives` lists the external drives again; otherwise the last list is reused (read when there is none yet).
    private func read(_ request: DiskRead, drives wantsDrives: Bool = false) async {
        guard !isRefreshing else {
            queuedRead = request.merged(with: queuedRead)
            queuedDrives = queuedDrives || wantsDrives
            return
        }
        isRefreshing = true
        let now = Date()
        var space: DiskSpaceSnapshot?
        switch request {
        case .fresh(let trash): space = await host?.diskSpace.refresh(trash: trash)
        case .latest: space = host?.diskSpace.snapshot
        }
        let reader = reader
        let disk = space?.disk
        let trash = space?.trash
        let known = wantsDrives ? nil : cachedDrives
        let reading = await runBlocking {
            CompanionStatus(disk: disk, memory: .read(), trash: trash, drives: known ?? reader.drives(), takenAt: now)
        }
        cachedDrives = reading.drives
        status = reading
        ejectErrors = ejectErrors.filter { id, _ in reading.drives.contains { $0.id == id } } // gone drives (M22 D24)
        isRefreshing = false
        evaluateNotifications(reading)
        if let next = queuedRead {
            let drives = queuedDrives
            queuedRead = nil
            queuedDrives = false
            await read(next, drives: drives)
        }
    }

    /// While macOS doesn't allow notifications, only the baseline (known drives, memory stretch) is kept:
    /// nothing counts as sent, so the first alert after the user allows them isn't held back by a cooldown.
    private func evaluateNotifications(_ reading: CompanionStatus) {
        let settings = settings
        let canPost = notifications.authorization == .allowed
        let notices = alertStore.update { state in
            var next = state
            let due = NotificationRules.evaluate(status: reading, settings: settings.notifications,
                                                 lastSmartCare: settings.lastSmartCare, now: reading.takenAt, state: &next)
            if canPost {
                state = next
                return due
            }
            state.knownDriveIDs = next.knownDriveIDs
            state.memoryElevatedSince = next.memoryElevatedSince
            if !due.isEmpty { Self.log.notice("\(due.count) notification(s) due but notifications aren't allowed") }
            return []
        }
        for notice in notices { notifications.post(notice, sound: settings.playSounds) }
    }
}
