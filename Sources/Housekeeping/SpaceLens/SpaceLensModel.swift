import AppKit
import HousekeepingCore
import os
import SwiftUI

let spaceLensLog = Logger(subsystem: "app.housekeeping", category: "space-lens")

/// Space Lens state: landing (target picker) → scanning → map → (review sheet) → acting → summary.
@MainActor @Observable
final class SpaceLensModel {
    enum Phase: Equatable { case landing, scanning, map, acting, summary }
    enum ListSort: String, CaseIterable { case size = "Size", name = "Name", date = "Date" }

    /// Below this, the map shows "Too small to visualise" (the list still shows everything).
    static let minimumMapSize: Int64 = 1_048_576

    let roots: Roots
    let policy: SpaceLensPolicy
    /// This Mac's firmlinks, read the first time a scan or a chosen folder needs them (M26 P25: not at launch).
    var firmlinks: FirmlinkMap {
        if let firmlinkCache { return firmlinkCache }
        let map = FirmlinkMap.system().rebased(roots)
        firmlinkCache = map
        return map
    }
    @ObservationIgnored private var firmlinkCache: FirmlinkMap?
    @ObservationIgnored private var targetsRefresh = 0
    private let trash: TrashService
    private let history: HistoryStore

    var phase: Phase = .landing
    var targets: [SpaceTarget] = []
    var target: SpaceTarget
    var targetError: String?

    var currentPath = ""
    var itemsVisited = 0
    var scanStarted = Date()
    private var progress: ScanProgress?

    var tree: SpaceTree?
    var scannedTarget: SpaceTarget?
    var usage: VolumeUsage?
    var isStale = false
    var isVolumeDisconnected = false
    @ObservationIgnored private var baselineAvailable: Int64?
    @ObservationIgnored private nonisolated(unsafe) var unmountObserver: (center: NotificationCenter, token: NSObjectProtocol)?
    var current: Int32 = SpaceTree.rootID
    private(set) var backStack: [Int32] = []
    private(set) var forwardStack: [Int32] = []
    var selection = SpaceSelection() {
        didSet { coveredCache = [:] }
    }
    var hovered: Int32? {
        didSet { hover.set(hovered) }
    }
    /// `hovered` as one flag per node, for the spheres and rows (M26 P17: a hover change updates two of each).
    @ObservationIgnored let hover = HoverState()
    /// Where the pointer is over the hovered sphere: its highlight leans that way (read by that sphere only).
    @ObservationIgnored let glint = SphereGlint()
    var listSort: ListSort = .size
    var isReviewing = false

    var actDone = 0
    var actTotal = 0
    var actCurrent = ""
    var lastResult: SpaceLensActions.TrashResult?
    var undoOutcome: UndoOutcome?
    /// An Undo is running: the button is disabled and a second click does nothing (M22 D2).
    var undoing = false

#if HOUSEKEEPER_DEV
    /// Screenshot seam (HK_AUTOPILOT only): stop the walk after this many entries.
    @ObservationIgnored var autopilotStopAfter: Int?
    /// Screenshot seam (HK_AUTOPILOT only): the real pointer doesn't change the hovered sphere.
    @ObservationIgnored var autopilotHoldsHover = false
    /// Benchmark seam (HK_AUTOPILOT=spaceLens:orbit only): bumping it runs the map's orbit benchmark.
    var autopilotBench = 0
#endif
    @ObservationIgnored var protectionCache: [Int32: SpaceLensPolicy.Protection?] = [:]
    @ObservationIgnored var childrenCache: [Int32: [SpaceNode]] = [:]
    @ObservationIgnored var sortedCache: [SortKey: [SpaceNode]] = [:]
    @ObservationIgnored var cloudCache: [SphereCloud.Key: SphereCloud] = [:]
    @ObservationIgnored var smallFilesCache: [Int32: [ListedEntry]] = [:]
    /// M26 P16: `selection.covers` walks every selected id's ancestry; once per node per selection, not per frame.
    @ObservationIgnored var coveredCache: [Int32: Bool] = [:]
    /// "N small files" rows the user opened or closed (otherwise `isExpanded` decides).
    var groupExpansion: [Int32: Bool] = [:]
    /// Called with every tree the map shows (a scan, then after each move to the Trash and Undo): the sidebar badge.
    @ObservationIgnored var onTreeChange: (@MainActor (SpaceTree) -> Void)?
    @ObservationIgnored var onCompleteScan: (@MainActor (SpaceTree, SpaceTarget, VolumeUsage?) -> Void)?

    init(roots: Roots, trash: TrashService, history: HistoryStore) {
        self.roots = roots
        self.trash = trash
        self.history = history
        policy = SpaceLensPolicy(roots: roots, pathGuard: trash.pathGuard)
        // M26 P25: no volume enumeration or file reads here (AppModel.init runs before first paint). Home is
        // offered at once; the landing view refreshes the rest when it appears.
        target = SpaceTarget(kind: .home, url: roots.home, name: "Home")
        targets = [target]
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] notification in
            let volumeURL = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            Task { @MainActor [weak self] in self?.handleVolumeUnmount(volumeURL) }
        }
        unmountObserver = (center, token)
    }

    deinit {
        if let unmountObserver {
            unmountObserver.center.removeObserver(unmountObserver.token)
        }
    }

    // MARK: Targets

    /// Lists the volumes off the main thread (a sleeping external disk may take a while to answer) and
    /// replaces `targets` when it's done; a newer refresh wins.
    func refreshTargets() {
        Task { await refreshTargetsNow() }
    }

    func refreshTargetsNow() async {
        targetsRefresh += 1
        let generation = targetsRefresh
        let roots = roots
        let found = await runBlocking { SpaceTargets.available(roots: roots) }
        guard generation == targetsRefresh else { return }
        if targets != found { targets = found }
        if let chosen = targets.first(where: { $0.id == target.id }), chosen != target { target = chosen }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = roots.home
        panel.prompt = "Choose"
        panel.message = "Choose a folder for Space Lens to map. Nothing is changed by scanning."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        useFolder(url)
    }

    func useFolder(_ url: URL) {
        switch SpaceTargets.folder(url, roots: roots, firmlinks: firmlinks) {
        case .success(let folder):
            target = folder
            targetError = nil
        case .failure(let error):
            targetError = error.description
        }
    }

    // MARK: Scanning

    func startScan() { startScan(target) }

    func startScan(_ target: SpaceTarget) {
        let progress = ScanProgress()
        self.progress = progress
        self.target = target
        currentPath = target.url.path
        itemsVisited = 0
        scanStarted = Date()
        discardResults()
        phase = .scanning
        var scanner = SpaceScanner()
        if let real = PathUtils.realPath(target.url.path) {
            scanner.excludedPaths = Set(firmlinks.exclusions(forWalkFrom: real))
        }
        scanner.privacyScope = PathUtils.realPath(roots.home.path)
#if HOUSEKEEPER_DEV
        if let limit = autopilotStopAfter {
            scanner.threadCount = 1
            scanner.willReadFolder = { _ in if progress.itemsVisited >= limit { progress.cancel() } }
        }
#endif
        let name = target.name
        let url = target.url
        let configured = scanner
        Task {
            let poller = Task { @MainActor in
                while !Task.isCancelled {
                    self.currentPath = progress.currentPath
                    self.itemsVisited = progress.itemsVisited
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            let tree = await runBlocking { configured.scan(url, name: name, progress: progress) }
            let usage = await runBlocking { VolumeUsage.of(url) }
            poller.cancel()
            guard self.progress === progress else { return } // replaced by a newer scan
            self.show(tree, usage: usage, for: target)
        }
    }

    /// Stop was confirmed: the walk ends and whatever was read so far is shown.
    func stopScan() { progress?.cancel() }

    func show(_ tree: SpaceTree, usage: VolumeUsage?, for target: SpaceTarget) {
        setTree(tree)
        self.usage = usage
        scannedTarget = target
        isStale = false
        isVolumeDisconnected = false
        baselineAvailable = usage?.available
        current = SpaceTree.rootID
        backStack = []
        forwardStack = []
        selection = SpaceSelection()
        phase = .map
        onCompleteScan?(tree, target, usage)
        Announce.post("Scan finished, the map is ready")
    }

    /// Confirmed "New Scan": drop the results and go back to the target picker.
    func discardResults() {
        tree = nil
        scannedTarget = nil
        usage = nil
        isStale = false
        isVolumeDisconnected = false
        baselineAvailable = nil
        selection = SpaceSelection()
        lastResult = nil
        undoOutcome = nil
        protectionCache = [:]
        childrenCache = [:]
        sortedCache = [:]
        cloudCache = [:]
        smallFilesCache = [:]
        groupExpansion = [:]
        hover.reset()
    }

    func newScan() {
        discardResults()
        refreshTargets()
        phase = .landing
    }

    private func setTree(_ tree: SpaceTree) {
        if self.tree?.rootURL != tree.rootURL { protectionCache = [:] }
        childrenCache = [:]
        sortedCache = [:]
        cloudCache = [:]
        smallFilesCache = [:]
        coveredCache = [:]
        hover.reset()
        self.tree = tree
        onTreeChange?(tree)
    }

    // MARK: Navigation

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func open(_ id: Int32) {
        guard let tree, id != current, tree[id].isDirectory, !tree.isGone(id) else { return }
        backStack.append(current)
        forwardStack.removeAll()
        current = id
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(current)
        current = previous
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(current)
        current = next
    }

    /// After a move to the Trash, step out of folders that are gone.
    private func pruneNavigation() {
        guard let tree else { return }
        backStack.removeAll { tree.isGone($0) }
        forwardStack.removeAll { tree.isGone($0) }
        while tree.isGone(current), current != SpaceTree.rootID { current = tree.parent(of: current) }
    }

    /// M24: where the user is working, read when the review sheet opens; the sheet warns, never blocks. Move waits
    /// for `workChecked` (a few seconds at most), so the warning is there before the choice.
    var work = WorkSignals()
    private(set) var workChecked = false

    func refreshWork() async {
        work = WorkSignals()
        workChecked = false
        work = await CleanupScanSetup.workNow(roots: roots)
        workChecked = true
    }

    /// Selected nodes in (or holding) a project being worked on, with the reason.
    var workingSelection: [(node: SpaceNode, reason: String)] {
        guard let tree, !work.isEmpty else { return [] }
        return selectedNodes.compactMap { node in work.activity(for: tree.url(of: node.id).path).map { (node, $0) } }
    }

    func path(of id: Int32) -> String {
        guard let tree else { return "" }
        return Format.path(tree.url(of: id).path, roots: roots)
    }

    func reveal(_ id: Int32) {
        guard let tree else { return }
        let url = tree.url(of: id)
        if tree[id].kind == .smallerFiles {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    // MARK: Acting

    func review() {
        guard !selection.isEmpty else { return }
        isReviewing = true
    }

    func confirmTrash() {
        guard phase == .map, let tree, !selection.isEmpty else { return } // M22 D3: one move at a time
        isReviewing = false
        actDone = 0
        actTotal = selection.ids.count
        actCurrent = ""
        phase = .acting
        let selection = selection
        let policy = policy
        let trash = trash
        Task {
            let result = await runBlocking {
                SpaceLensActions.trash(selection, in: tree, policy: policy, service: trash) { done, total, current in
                    Task { @MainActor in
                        self.actDone = done
                        self.actTotal = total
                        self.actCurrent = current
                    }
                }
            }
            history.append(HistoryEntry(module: .spaceLens, action: "Moved to Trash",
                                        count: result.outcome.moved.count, bytes: result.outcome.bytesFreed,
                                        batch: result.outcome.batch))
            lastResult = result
            undoOutcome = nil
            setTree(result.after)
            isStale = true
            // Moved items are gone and refused ones are reported in the summary: start fresh.
            self.selection = SpaceSelection()
            pruneNavigation()
            phase = .summary
            Announce.moved(result.outcome)
        }
    }

    func undo() {
        guard let result = lastResult, !undoing else { return }
        undoing = true
        let trash = trash
        Task {
            let (undo, restored) = await runBlocking { SpaceLensActions.undo(result, service: trash) }
            history.append(HistoryEntry(module: .spaceLens, action: "Put back from Trash", count: undo.restored.count,
                                        bytes: undo.restored.reduce(0) { $0 + $1.bytes }, restoredBatch: result.outcome.batch))
            undoOutcome = undo
            setTree(restored)
            isStale = true
            undoing = false
            Announce.putBack(undo)
        }
    }

    /// Marks the scan stale when live free space drifts materially from the scan baseline.
    func noteLiveDisk(_ disk: DiskStatus?) {
        guard let disk else { return }
        if let baseline = baselineAvailable {
            if abs(disk.available - baseline) >= DiskSpaceChangeTracker.defaultThreshold {
                isStale = true
            }
        } else {
            baselineAvailable = disk.available
        }
    }

    func coverage(diskStatus: DiskStatus?) -> SpaceCoverage? {
        guard let tree else { return nil }
        return SpaceCoverage(
            tree: tree,
            target: scannedTarget,
            usage: usage,
            diskStatus: diskStatus,
            isStale: isStale,
            isVolumeDisconnected: isVolumeDisconnected
        )
    }

    private func handleVolumeUnmount(_ volumeURL: URL?) {
        guard let volumeURL, let scannedURL = scannedTarget?.url else { return }
        let unmounted = PathUtils.normalize(volumeURL.path)
        guard unmounted != "/" else { return }
        let scanned = PathUtils.normalize(scannedURL.path)
        if scanned == unmounted || scanned.hasPrefix(unmounted + "/") {
            isVolumeDisconnected = true
            isStale = true
        }
    }

    func backToMap() {
        lastResult = nil
        undoOutcome = nil
        phase = .map
    }

    var ledgerError: String? { trash.ledger.lastError }

    /// The node at a path relative to the scanned folder, used by Time Lens and development navigation.
    func node(at relative: String) -> Int32? {
        var id = SpaceTree.rootID
        for part in relative.split(separator: "/") {
            guard let child = children(of: id).first(where: { $0.name == part }) else { return nil }
            id = child.id
        }
        return id
    }

#if HOUSEKEEPER_DEV
    // MARK: Screenshots (development builds, HK_AUTOPILOT only)

    func previewScanning(path: String, items: Int) {
        currentPath = path
        itemsVisited = items
        scanStarted = Date().addingTimeInterval(-3.4)
        phase = .scanning
    }

#endif
}
