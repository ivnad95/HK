import AppKit
import HousekeepingCore
import SwiftUI

/// The app's one view of the startup disk (M14D): free space, the Trash total and the last notable change. Shared by
/// the sidebar ring, the menu-bar disk card, Space Lens's disk bar and the clean summaries.
///
/// `DiskSpaceMonitor` (Core) decides when to read: every 30 s while one of those views is visible, when the Trash
/// changes, when Housekeeper moves or puts back something, and on the requests added here (app activation, volume
/// mount/unmount). This mirrors its snapshots on the main actor. Read-only throughout.
@MainActor @Observable
final class DiskSpaceModel {
    private(set) var snapshot: DiskSpaceSnapshot?
    /// A change of at least 50 MB, shown for a few seconds ("+1.2 GB").
    private(set) var blip: DiskSpaceBlip?
    /// M25: Finder is emptying the Trash at the sidebar's request (the sheet sets it; the ring shows it).
    var emptying = false

    @ObservationIgnored private(set) var roots: Roots?
    @ObservationIgnored private var monitor: DiskSpaceMonitor?
    @ObservationIgnored private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    @ObservationIgnored private var blipTask: Task<Void, Never>?

    static let blipDuration: Duration = .seconds(6)

    /// Called once from `AppModel.registerModules()`, before anything reads it.
    func start(roots: Roots) {
        guard monitor == nil else { return }
        self.roots = roots
        let monitor = DiskSpaceMonitor(roots: roots) { [weak self] snapshot in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.apply(snapshot) } }
        }
        self.monitor = monitor
        observe(NotificationCenter.default, NSApplication.didBecomeActiveNotification, .activation)
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observe(NSWorkspace.shared.notificationCenter, name, .volumes)
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ trigger: DiskSpaceMonitor.Trigger) {
        let monitor = monitor
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in monitor?.request(trigger) }
        observers.append((center, token))
    }

    // MARK: Interest

    /// A view showing the disk is on screen in a visible window, or not any more.
    func setVisible(_ visible: Bool, consumer: String) { monitor?.setVisible(visible, consumer: consumer) }

    /// Keeps the Trash watch running with nothing on screen (the menu-bar notifications).
    func setBackgroundInterest(_ isOn: Bool, owner: String) { monitor?.setBackgroundInterest(isOn, owner: owner) }

    /// Reads now (the Trash too, when asked) and waits for the result.
    @discardableResult
    func refresh(trash: Bool = false) async -> DiskSpaceSnapshot? {
        guard let monitor else { return nil }
        let snapshot = await monitor.refresh(trash: trash)
        apply(snapshot)
        return snapshot
    }

    /// Whether `url` is on the disk this model reads (Space Lens shows the live figure then).
    func readsDisk(of url: URL) async -> Bool {
        guard let roots else { return false }
        return await runBlocking { DiskSpaceMonitor.readsDisk(of: url, roots: roots) }
    }

    private func apply(_ new: DiskSpaceSnapshot) {
        guard new.sequence > (snapshot?.sequence ?? 0) else { return } // a late delivery of an older reading
        snapshot = new
        if let delta = new.change { showBlip(delta) }
    }

    private func showBlip(_ delta: Int64) {
        blip = DiskSpaceBlip(delta: delta)
        blipTask?.cancel()
        blipTask = Task { [weak self] in
            try? await Task.sleep(for: Self.blipDuration)
            guard !Task.isCancelled else { return }
            self?.blip = nil
        }
    }

    // MARK: Texts

    var disk: DiskStatus? { snapshot?.disk }
    var trash: TrashStatus? { snapshot?.trash }

    /// "58.4 GB free".
    var freeText: String? { disk.map { DiskSpaceFormat.free($0.available) } }
    /// "of 494.4 GB".
    var totalText: String? { disk.map { DiskSpaceFormat.total($0.total) } }
    /// "12.3 GB in the Trash, empty it to free the space", or the Full Disk Access note.
    var trashNote: String? { TrashUsage.note(trash) }
    /// "Includes 37.6 GB macOS can free automatically", above 1 GB.
    var purgeableNote: String? { DiskSpaceFormat.purgeableNote(disk) }

    /// Less than a tenth left: rings turn to the caution colour.
    var isLow: Bool {
        guard let disk, disk.total > 0 else { return false }
        return Double(disk.available) / Double(disk.total) < 0.1
    }

    /// Everything at once, for tooltips and VoiceOver.
    var explanation: String {
        guard let disk else { return "Reading the startup disk…" }
        let head = DiskSpaceFormat.free(disk.available) + " " + DiskSpaceFormat.total(disk.total)
        return ([head, purgeableNote, trashNote].compactMap { $0 }).joined(separator: ". ") + "."
    }
}

/// Free space just changed by at least 50 MB (positive: more free).
struct DiskSpaceBlip: Equatable, Identifiable {
    let id = UUID()
    let delta: Int64

    /// "+1.2 GB", "−300 MB".
    var text: String { DiskSpaceFormat.change(delta) }
}
