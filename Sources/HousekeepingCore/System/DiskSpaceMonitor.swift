import Darwin
import Foundation

/// One reading of the startup disk and its Trash: what the sidebar ring, the menu-bar disk card and Space Lens show.
public struct DiskSpaceSnapshot: Sendable, Equatable {
    public var disk: DiskStatus?
    /// nil until the Trash has been measured once.
    public var trash: TrashStatus?
    /// Free space moved by at least the change threshold with this reading (positive: more free space).
    public var change: Int64?
    public var takenAt: Date
    /// Counts readings (1, 2, …), so a late delivery never replaces a newer one.
    public var sequence: Int

    public init(disk: DiskStatus? = nil, trash: TrashStatus? = nil, change: Int64? = nil, takenAt: Date = Date(),
                sequence: Int = 0) {
        self.disk = disk
        self.trash = trash
        self.change = change
        self.takenAt = takenAt
        self.sequence = sequence
    }
}

/// Keeps the startup disk's free space and the Trash total current. Read-only throughout.
/// - Every `interval` (30 s) while at least one view showing it is visible; paused while none is.
/// - When the Trash changes: a debounced watch on `~/.Trash` (moves in, Put Back, emptying it in Finder).
/// - When Housekeeper moves or puts back something: a debounced watch on its Undo ledger. It covers what the Trash
///   watch can't see (no access to the Trash, a Trash folder that didn't exist yet, HK_ROOT fixtures).
/// - On request: app activation, volume mount/unmount, a summary that wants the new Trash total.
///
/// The watches run while a view is visible or a background owner (the menu-bar notifications) asks for them.
/// Requests that arrive while nothing is interested are dropped; resuming reads again, and re-measures the Trash
/// if it wasn't watched meanwhile. State lives on one serial queue; the blocking reads run on another, so callers
/// (the main thread) never wait for a Trash walk.
public final class DiskSpaceMonitor: @unchecked Sendable {
    public enum Trigger: String, Sendable, CaseIterable {
        case resumed, timer, activation, volumes, trash, ownAction, settle, request
    }

    /// The two readings, swappable in tests.
    public struct Readers: Sendable {
        public var disk: @Sendable () -> DiskStatus?
        public var trash: @Sendable () -> TrashStatus

        public init(disk: @escaping @Sendable () -> DiskStatus?, trash: @escaping @Sendable () -> TrashStatus) {
            self.disk = disk
            self.trash = trash
        }

        public static func live(_ roots: Roots) -> Readers {
            Readers(disk: { DiskStatus.read(roots.root) }, trash: { TrashUsage.measure(roots) })
        }
    }

    public struct Timing: Sendable {
        public var interval: DispatchTimeInterval
        public var leeway: DispatchTimeInterval
        public var debounce: DispatchTimeInterval
        /// One more disk read after the Trash changed: APFS can hand space back a moment after files are deleted.
        public var settle: DispatchTimeInterval

        public init(interval: DispatchTimeInterval = .seconds(30), leeway: DispatchTimeInterval = .seconds(1),
                    debounce: DispatchTimeInterval = .milliseconds(600), settle: DispatchTimeInterval = .seconds(3)) {
            self.interval = interval
            self.leeway = leeway
            self.debounce = debounce
            self.settle = settle
        }
    }

    public let trashFolder: URL
    /// Housekeeper's Undo ledger (`TrashService`): rewritten on every move to the Trash and every put back.
    public let ledgerFile: URL
    private let readers: Readers
    private let timing: Timing
    private let onUpdate: @Sendable (DiskSpaceSnapshot) -> Void

    private let state = DispatchQueue(label: "app.housekeeping.disk-space")
    private let work = DispatchQueue(label: "app.housekeeping.disk-space.read", qos: .utility)

    // Touched only on `state`.
    private var visible: Set<String> = []
    private var background: Set<String> = []
    private var timer: DispatchSourceTimer?
    private var trashWatch: FolderChangeMonitor?
    private var trashStamp: FileStamp?
    private var ledgerWatch: FolderChangeMonitor?
    private var ledgerStamp: FileStamp?
    private var watchProblems: [String: String] = [:]
    private var pending: Job?
    private var isReading = false
    /// The Trash may have changed without us seeing it (not watched); the next reading measures it again.
    private var trashStale = true
    private var tracker: DiskSpaceChangeTracker
    private var current = DiskSpaceSnapshot()
    private var settleGeneration = 0

    private struct Job: Sendable {
        var trash = false
        var triggers: Set<Trigger> = []
        var waiters: [CheckedContinuation<DiskSpaceSnapshot, Never>] = []
    }

    public init(roots: Roots, readers: Readers? = nil, timing: Timing = Timing(),
                threshold: Int64 = DiskSpaceChangeTracker.defaultThreshold,
                onUpdate: @escaping @Sendable (DiskSpaceSnapshot) -> Void = { _ in }) {
        trashFolder = TrashUsage.folder(roots)
        // Same file as `TrashService(roots:)` writes (a test keeps the two in step).
        ledgerFile = roots.appData.appendingPathComponent("trash-ledger.json")
        self.readers = readers ?? .live(roots)
        self.timing = timing
        self.onUpdate = onUpdate
        tracker = DiskSpaceChangeTracker(threshold: threshold)
    }

    deinit { timer?.cancel() }

    // MARK: Interest

    /// A view showing the disk is on screen (true) or not any more (false). The periodic reading runs while at least
    /// one is visible; the first one to appear gets a fresh reading at once.
    public func setVisible(_ isVisible: Bool, consumer: String) {
        state.async { [self] in
            let wasTicking = !visible.isEmpty
            let wasActive = isActive
            if isVisible { visible.insert(consumer) } else { visible.remove(consumer) }
            applyActivity()
            if !wasTicking, !visible.isEmpty { enqueue(.resumed, trash: trashStale || !wasActive) }
        }
    }

    /// Keeps the watches (not the timer) running while nothing is visible: the menu-bar notifications need to hear
    /// about a large Trash.
    public func setBackgroundInterest(_ isOn: Bool, owner: String) {
        state.async { [self] in
            let wasActive = isActive
            if isOn { background.insert(owner) } else { background.remove(owner) }
            applyActivity()
            if !wasActive, isActive { enqueue(.resumed, trash: trashStale) }
        }
    }

    /// Something happened that may have changed the free space (app activation, a volume mounted). Dropped while
    /// nothing is interested: resuming reads anyway.
    public func request(_ trigger: Trigger) {
        state.async { [self] in
            guard isActive else { return }
            enqueue(trigger, trash: trashStale || trigger == .trash || trigger == .ownAction)
        }
    }

    /// Reads now, paused or not, and returns the new snapshot. `trash`: measure the Trash as well.
    public func refresh(trash: Bool = false) async -> DiskSpaceSnapshot {
        await withCheckedContinuation { continuation in
            state.async { [self] in enqueue(.request, trash: trash || trashStale, waiter: continuation) }
        }
    }

    /// Stops the timer and the watches until something is interested again.
    public func stop() {
        state.sync {
            visible = []
            background = []
            applyActivity()
        }
    }

    // MARK: Inspection (brief waits on the state queue; tests and logs)

    public var latest: DiskSpaceSnapshot? { state.sync { current.sequence > 0 ? current : nil } }
    public var isTicking: Bool { state.sync { timer != nil } }
    public var isWatchingTrash: Bool { state.sync { trashWatch != nil } }
    public var isWatchingLedger: Bool { state.sync { ledgerWatch != nil } }

    // MARK: Activity

    private var isActive: Bool { !visible.isEmpty || !background.isEmpty }

    private func applyActivity() {
        if !visible.isEmpty, timer == nil {
            let timer = DispatchSource.makeTimerSource(queue: state)
            timer.schedule(deadline: .now() + timing.interval, repeating: timing.interval, leeway: timing.leeway)
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        } else if visible.isEmpty, let timer {
            timer.cancel()
            self.timer = nil
        }
        if isActive { startWatches() } else { stopWatches() }
    }

    private func tick() {
        checkTrashFolder()
        enqueue(.timer, trash: trashStale)
    }

    // MARK: Watches

    private func startWatches() {
        if trashWatch == nil, let watch = watch(trashFolder, { $0.trashChanged() }) {
            trashWatch = watch
            trashStamp = FileStamp(trashFolder.path)
        }
        if ledgerWatch == nil, let watch = watch(ledgerFile.deletingLastPathComponent(), { $0.ledgerFolderChanged() }) {
            ledgerWatch = watch
            ledgerStamp = FileStamp(ledgerFile.path)
        }
    }

    private func stopWatches() {
        guard trashWatch != nil || ledgerWatch != nil else { return }
        trashWatch?.stop()
        trashWatch = nil
        ledgerWatch?.stop()
        ledgerWatch = nil
        trashStale = true
    }

    /// A started watch, or nil (retried after each reading). Without Full Disk Access macOS won't let us watch the
    /// Trash; the Trash then shows "needs Full Disk Access" and is re-measured on every reading (it fails fast).
    private func watch(_ folder: URL, _ handler: @escaping @Sendable (DiskSpaceMonitor) -> Void) -> FolderChangeMonitor? {
        let monitor = FolderChangeMonitor(folder: folder, debounce: timing.debounce) { [weak self] in
            self?.state.async { [weak self] in
                if let self { handler(self) }
            }
        }
        let result = monitor.start()
        let problem: String? = switch result {
        case .watching: nil
        case .needsPermission: "needs Full Disk Access"
        case .unavailable(let reason): reason
        }
        if watchProblems[folder.path] != problem {
            watchProblems[folder.path] = problem
            if let problem { coreLog.notice("disk space: not watching \(folder.path, privacy: .public): \(problem, privacy: .public)") }
        }
        return result == .watching ? monitor : nil
    }

    private func trashChanged() {
        guard trashWatch != nil else { return } // stopped meanwhile
        checkTrashFolder()
        enqueue(.trash, trash: true)
    }

    /// The Trash folder itself was replaced (deleted and made again): the old watch would see nothing more.
    private func checkTrashFolder() {
        guard trashWatch != nil, !FileStamp(trashFolder.path).sameFile(as: trashStamp) else { return }
        trashWatch?.stop()
        trashWatch = nil
        trashStale = true
        if isActive { startWatches() }
    }

    /// Something in Housekeeper's data folder changed. Only a rewritten Undo ledger counts (settings and history
    /// are written there too).
    private func ledgerFolderChanged() {
        guard ledgerWatch != nil else { return }
        let stamp = FileStamp(ledgerFile.path)
        guard stamp != ledgerStamp else { return }
        ledgerStamp = stamp
        enqueue(.ownAction, trash: true)
    }

    // MARK: Reading

    /// Requests that arrive while a reading runs merge into the next one.
    private func enqueue(_ trigger: Trigger, trash: Bool, waiter: CheckedContinuation<DiskSpaceSnapshot, Never>? = nil) {
        var job = pending ?? Job()
        job.trash = job.trash || trash
        job.triggers.insert(trigger)
        if let waiter { job.waiters.append(waiter) }
        pending = job
        readIfIdle()
    }

    private func readIfIdle() {
        guard !isReading, let job = pending else { return }
        pending = nil
        isReading = true
        let readers = readers
        work.async { [self] in
            let disk = readers.disk()
            let trash = job.trash ? readers.trash() : nil
            state.async { [self] in finish(job, disk: disk, trash: trash) }
        }
    }

    private func finish(_ job: Job, disk: DiskStatus?, trash: TrashStatus?) {
        isReading = false
        var snapshot = current
        snapshot.disk = disk
        if let trash {
            snapshot.trash = trash
            if trashWatch != nil, trash.state == .measured { trashStale = false }
        }
        snapshot.change = tracker.record(disk)
        snapshot.takenAt = Date()
        snapshot.sequence += 1
        current = snapshot
        if isActive { startWatches() } // the Trash folder appeared, or access was granted
        onUpdate(snapshot)
        for waiter in job.waiters { waiter.resume(returning: snapshot) }
        if job.triggers.contains(.trash) || job.triggers.contains(.ownAction) { scheduleSettle() }
        readIfIdle()
    }

    private func scheduleSettle() {
        settleGeneration += 1
        let generation = settleGeneration
        state.asyncAfter(deadline: .now() + timing.settle) { [weak self] in
            guard let self, generation == self.settleGeneration, self.isActive else { return }
            self.enqueue(.settle, trash: false)
        }
    }

    // MARK: Volumes

    /// True when `url` is on the disk this monitor reads: the volume of `roots.root` or of the home folder. On APFS
    /// the system and data volumes share one container, so they share one free-space figure.
    public static func readsDisk(of url: URL, roots: Roots) -> Bool {
        guard let volume = volumePath(url) else { return false }
        return [roots.root, roots.home].compactMap(volumePath).contains(volume)
    }

    static func volumePath(_ url: URL) -> String? {
        do {
            return try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.volumeURLKey]).volume?.path
        } catch {
            coreLog.notice("no volume for \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

/// Which file a path names right now (device and inode) and when it last changed; nil when nothing is there.
struct FileStamp: Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let seconds: Int
    let nanoseconds: Int
    let size: Int64

    init?(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        seconds = info.st_mtimespec.tv_sec
        nanoseconds = info.st_mtimespec.tv_nsec
        size = info.st_size
    }
}

extension Optional where Wrapped == FileStamp {
    /// Same file (not necessarily unchanged): a folder whose contents changed is still the same folder.
    func sameFile(as other: FileStamp?) -> Bool {
        switch (self, other) {
        case (nil, nil): true
        case let (lhs?, rhs?): lhs.device == rhs.device && lhs.inode == rhs.inode
        default: false
        }
    }
}
