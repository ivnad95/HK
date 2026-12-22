import AppKit
import HousekeepingCore
import os
import SwiftUI

/// M17 quick actions in the menu-bar window: Free Up RAM (macOS's own purge), Quit Idle Apps (a polite quit after
/// review) and Flush DNS. A user-directed scope change: SPEC §5 lists "Free up RAM" as a v1 non-goal, and the copy
/// says plainly what it does and doesn't do — the purge drops a cache macOS refills on demand, so no result claims
/// that memory was freed.
/// Each action runs only from its panel's confirm button. Admin steps go through `PerformanceModel.runQuickTask`
/// (the helper when it's on, otherwise the password prompt; simulated under a development root). Quitting goes
/// through `CompanionLiveModel.quit`, which never forces and is refused under a development root.
@MainActor @Observable
final class CompanionQuickActions {
    enum Action: String, CaseIterable, Identifiable, Sendable {
        case freeMemory, quitIdle, flushDNS
        /// M23: the three below as one reviewed list (junk → cache → idle apps), each through its own path.
        case freeUp
        var id: String { rawValue }
        /// The tiles; "Free up now" is the row above them.
        static let tiles: [Action] = [.freeMemory, .quitIdle, .flushDNS]

        /// The maintenance task behind it (Quit Idle Apps needs no administrator rights).
        var task: MaintenanceTaskID? {
            switch self {
            case .freeMemory: .freeMemory
            case .flushDNS: .flushDNS
            case .quitIdle, .freeUp: nil
            }
        }
    }

    enum Phase: Equatable {
        case reviewing
        case running
        case finished(Result)
    }

    struct Result: Equatable {
        let succeeded: Bool
        let title: String
        let detail: String
        /// A few words for the combined "Free up now" result; the title when empty.
        var brief = ""
        var short: String { brief.isEmpty ? title : brief }
    }

    /// The tile whose panel is open.
    private(set) var open: Action?
    private(set) var phase: Phase = .reviewing
    private(set) var idleApps: [IdleApp] = []
    private(set) var idleLoaded = false
    var idleSelection: Set<Int32> = []
    /// "Free up now" parts the user unticked (the plan itself is rebuilt from live figures).
    var freeUpUnticked: Set<FreeUpPlan.Part.Kind> = []
    /// Which part "Free up now" is on while it runs.
    private(set) var freeUpStep: FreeUpPlan.Part.Kind?
    /// Which app was in front when, since Housekeeper started (memory only).
    private(set) var activity = AppActivity()

    @ObservationIgnored weak var companion: CompanionModel?
    @ObservationIgnored private var idleRead = UUID()
    @ObservationIgnored private var activityObservers: [NSObjectProtocol] = []
    private static let log = Logger(subsystem: "app.housekeeping", category: "companion")

    var isRunning: Bool { phase == .running }
    var selectedIdleApps: [MemoryApp] { idleApps.filter { idleSelection.contains($0.app.pid) }.map(\.app) }
    /// Housekeeper has watched long enough for an app to count as idle.
    var watchedLongEnough: Bool { Date().timeIntervalSince(activity.watchingSince) >= IdleApps.threshold }

    /// "Free up now", from the cleaner's last scan, the live cache figure and the ticked idle apps.
    var freeUpPlan: FreeUpPlan {
        var junk: FreeUpPlan.Junk?
        var scanning = false
        switch companion?.cleaner.phase {
        case .found(let plan), .confirming(let plan):
            junk = FreeUpPlan.Junk(bytes: plan.bytes, count: plan.count, categories: plan.categories.map(\.title),
                                   needsAccess: plan.needsAccess)
        case .scanning: scanning = true
        default: break
        }
        var plan = FreeUpPlan(junk: junk, scanning: scanning, cachedMemory: companion?.live.memory?.cached,
                              idleApps: idleApps.filter { idleSelection.contains($0.app.pid) })
        plan.selected.subtract(freeUpUnticked)
        return plan
    }

    /// Notes which app comes to the front, from launch on (`CompanionModel.start`). Nothing is stored or sent.
    func startWatchingActivity() {
        guard activityObservers.isEmpty else { return }
        if let front = NSWorkspace.shared.frontmostApplication { activity.activated(front.processIdentifier) }
        let center = NSWorkspace.shared.notificationCenter
        activityObservers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                                    queue: .main) { [weak self] note in
            guard let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            else { return }
            MainActor.assumeIsolated { self?.activity.activated(pid) }
        })
        activityObservers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil,
                                                    queue: .main) { [weak self] note in
            guard let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            else { return }
            MainActor.assumeIsolated { self?.activity.forget(pid) }
        })
    }

    /// Opens a tile's panel, or closes it when it's already open. Nothing runs until the panel's confirm button.
    func toggle(_ action: Action) {
        guard !isRunning else { return }
        if open == action, phase == .reviewing {
            open = nil
            return
        }
        open = action
        phase = .reviewing
        if action == .quitIdle || action == .freeUp { Task { await refreshIdleApps(resetSelection: true) } }
        if action == .freeUp {
            freeUpUnticked = []
            // A read-only scan, so the list shows real figures before anything is confirmed.
            if case .idle = companion?.cleaner.phase { companion?.cleaner.scan() }
        }
    }

    func close() {
        guard !isRunning else { return }
        open = nil
        phase = .reviewing
    }

    /// The window opened: an old result isn't news any more. The idle list is read again only while the Clean tab
    /// can be seen (M26 P14: it's a full process walk, and it ran on every open of the Live tab too).
    func windowOpened(onCleanTab: Bool) {
        if case .finished = phase { close() }
        if onCleanTab { cleanTabShown() }
    }

    /// The Clean tab came on screen (the window opened on it, or the user switched to it): the idle list is read again.
    func cleanTabShown() {
        Task { await refreshIdleApps(resetSelection: open != .quitIdle) }
    }

    /// False when the action runs through Housekeeper's helper.
    func asksForPassword(_ action: Action) -> Bool {
        if action == .freeUp { return freeUpPlan.selected.contains(.memory) && asksForPassword(.freeMemory) }
        guard let task = action.task else { return false }
        return companion?.hostModel?.performance?.asksForPassword(task) ?? true
    }

#if HOUSEKEEPER_DEV
    /// Autopilot screenshots only (`actions-idle-list`): count from `seconds` ago, so the list has something to show.
    func backdateWatching(by seconds: TimeInterval) { activity = AppActivity(watchingSince: Date().addingTimeInterval(-seconds)) }
#endif

    // MARK: Idle apps (read-only)

    func refreshIdleApps(resetSelection: Bool) async {
        let id = UUID()
        idleRead = id
        let running = NSWorkspace.shared.runningApplications.map(CompanionLiveModel.info)
        let regular = Set(running.filter { $0.kind == .regular && !$0.isTerminated }.map(\.pid))
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let footprints = await runBlocking { MemoryApps.footprints(of: regular) }
        guard idleRead == id else { return } // a newer read is on its way
        let found = IdleApps.find(running, activity: activity, footprints: footprints, frontmost: frontmost,
                                  ownBundleID: Bundle.main.bundleIdentifier, ownPID: getpid())
        idleApps = found
        idleLoaded = true
        let present = Set(found.map(\.app.pid))
        idleSelection = resetSelection ? IdleApps.defaultSelection(found) : idleSelection.intersection(present)
    }

    func toggleSelection(_ app: MemoryApp) {
        guard !isRunning else { return }
        if idleSelection.contains(app.pid) { idleSelection.remove(app.pid) } else { idleSelection.insert(app.pid) }
    }

    func toggleFreeUpPart(_ kind: FreeUpPlan.Part.Kind) {
        guard !isRunning else { return }
        if freeUpUnticked.contains(kind) { freeUpUnticked.remove(kind) } else { freeUpUnticked.insert(kind) }
    }

    // MARK: Confirm and run

    /// The panel's confirm button: the only way an action runs.
    func confirm() {
        guard let action = open, phase == .reviewing else { return }
        if action == .quitIdle, selectedIdleApps.isEmpty { return }
        if action == .freeUp, freeUpPlan.selectedParts.isEmpty { return }
        let confirmation = UserConfirmation()
        phase = .running
        Self.log.notice("quick action \(action.rawValue, privacy: .public) confirmed")
        Task {
            let result: Result = switch action {
            case .freeMemory: await freeMemory(confirmation)
            case .flushDNS: await flushDNS(confirmation)
            case .quitIdle: await quitIdleApps()
            case .freeUp: await freeUp(confirmation)
            }
            Self.log.notice("quick action \(action.rawValue, privacy: .public): \(result.title, privacy: .public)")
            phase = .finished(result)
            Announce.post(result.detail.isEmpty ? result.title : "\(result.title). \(result.detail)")
            if action == .quitIdle || action == .freeUp { await refreshIdleApps(resetSelection: true) }
        }
    }

    private func freeMemory(_ confirmation: UserConfirmation) async -> Result {
        guard let performance = companion?.hostModel?.performance else { return Self.notReady }
        let before = await runBlocking { MemoryFigures.read() }
        let outcome = await performance.runQuickTask(.freeMemory, confirmed: confirmation)
        if let early = Self.unfinished(outcome) { return early }
        try? await Task.sleep(for: .seconds(1)) // let the counters settle
        let after = await runBlocking { MemoryFigures.read() }
        guard let before, let after else {
            return Result(succeeded: true, title: "Cache dropped",
                          detail: "macOS dropped its file cache. The memory figures couldn't be read to measure it.")
        }
        let relief = MemoryRelief(before: before, after: after)
        Self.log.notice("free up RAM: cache \(relief.cachedBefore) → \(relief.cachedAfter) bytes")
        let noticeable = relief.cacheDropped >= MemoryRelief.noticeable
        // The purge drops the file cache; macOS refills it on demand, so the result says "cache dropped" rather than
        // claiming that RAM was freed.
        return Result(succeeded: true, title: noticeable ? "Cache dropped" : "Done", detail: relief.summary,
                      brief: noticeable ? "\(Format.memory(relief.cacheDropped)) of cache dropped" : "little cache to drop")
    }

    private func flushDNS(_ confirmation: UserConfirmation) async -> Result {
        guard let performance = companion?.hostModel?.performance else { return Self.notReady }
        let outcome = await performance.runQuickTask(.flushDNS, confirmed: confirmation)
        if let early = Self.unfinished(outcome) { return early }
        return Result(succeeded: true, title: "DNS cache flushed", detail: "Websites are looked up fresh from now on.")
    }

    private func quitIdleApps() async -> Result {
        guard let live = companion?.live else { return Self.notReady }
        let picked = selectedIdleApps
        for app in picked { live.quit(app) }
        func gone(_ app: MemoryApp) -> Bool { NSRunningApplication(processIdentifier: app.pid)?.isTerminated ?? true }
        func refused(_ app: MemoryApp) -> Bool { if case .refused = live.quitStates[app.pid] { true } else { false } }
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, !picked.allSatisfy({ gone($0) || refused($0) }) {
            try? await Task.sleep(for: .milliseconds(400))
        }
        let quit = picked.filter(gone)
        let declined = picked.filter { !gone($0) && refused($0) }
        let open = picked.filter { !gone($0) && !refused($0) }
        let held = quit.reduce(UInt64(0)) { $0 + $1.footprint }
        var lines: [String] = []
        if !quit.isEmpty { lines.append("They were holding \(Format.memory(held)), which macOS can use again.") }
        if !open.isEmpty {
            lines.append("Still open: \(Self.names(open)). It may be waiting for you to save.")
        }
        if let first = declined.first, case .refused(let reason) = live.quitStates[first.pid] {
            lines.append("Not quit: \(Self.names(declined)). \(reason)")
        }
        let title = quit.count == picked.count ? "Quit \(Self.apps(quit.count))"
            : quit.isEmpty ? "No app quit" : "Quit \(quit.count) of \(Self.apps(picked.count))"
        return Result(succeeded: !quit.isEmpty, title: title, detail: lines.joined(separator: " "),
                      brief: quit.isEmpty ? "no app quit" : "\(Self.apps(quit.count)) quit")
    }

    // MARK: Free up now (M23)

    /// Runs the ticked parts in order, each through the path its own tile uses; one combined result.
    private func freeUp(_ confirmation: UserConfirmation) async -> Result {
        var results: [Result] = []
        for part in freeUpPlan.selectedParts {
            freeUpStep = part.kind
            switch part.kind {
            case .junk: results.append(await cleanJunk())
            case .memory: results.append(await freeMemory(confirmation))
            case .idleApps: results.append(await quitIdleApps())
            }
        }
        freeUpStep = nil
        let done = results.filter(\.succeeded).count
        // "Done", not "Freed up": the junk part only moves files to the \(TrashWording.name), and the memory part
        // drops a cache macOS refills on demand. The detail line says what each part did.
        let title = done == results.count ? "Done" : done == 0 ? "Didn't finish" : "Partly done"
        return Result(succeeded: done == results.count, title: title, detail: results.map(\.short).joined(separator: " · "))
    }

    /// The menu-bar clean's own confirmed path (`CompanionCleaner.confirm`: TrashService, History, Undo). Only a
    /// fresh list the user saw in the Disk card moves; no scan is started here, so nothing can move unreviewed.
    private func cleanJunk() async -> Result {
        guard let cleaner = companion?.cleaner else { return Self.notReady }
        let hasPlan = switch cleaner.phase { case .found, .confirming: true; default: false }
        guard hasPlan else {
            return Result(succeeded: false, title: "Not checked", detail: "Scan the Disk card first.", brief: "junk skipped, not scanned")
        }
        guard Date().timeIntervalSince(cleaner.phaseDate) <= CompanionCleaner.staleAfter else {
            return Result(succeeded: false, title: "Out of date", detail: "The junk list went stale. Scan again.",
                          brief: "junk list went stale, scan again")
        }
        if case .found(let plan) = cleaner.phase, plan.isEmpty {
            return Result(succeeded: true, title: "No safe junk", detail: "", brief: "no safe junk found")
        }
        cleaner.requestClean()
        cleaner.confirm()
        guard case .cleaning = cleaner.phase else {
            return Result(succeeded: false, title: "Didn't run", detail: "The clean didn't start.", brief: "clean didn't start")
        }
        // Done/Undo in the Disk card can move the phase on; any of those ends the wait rather than leaving it spinning.
        let settled = await Self.wait(seconds: 600) {
            switch cleaner.phase { case .cleaning: false; default: true }
        }
        guard settled, case .cleaned(let receipt) = cleaner.phase else {
            return Result(succeeded: false, title: "Didn't finish", detail: "The clean didn't finish.", brief: "clean didn't finish")
        }
        let moved = "\(Format.bytes(receipt.bytes)) moved to the \(TrashWording.name)"
        let held = receipt.failures.isEmpty ? "" : " · \(receipt.failures.count) left in place"
        return Result(succeeded: receipt.moved > 0, title: "Moved to the \(TrashWording.name)", detail: moved + held, brief: moved + held)
    }

    private static func wait(seconds: Double, until condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
    }

    func done() { close() }

    // MARK: Text

    private static let notReady = Result(succeeded: false, title: "Not ready",
                                         detail: "HouseKeeper is still starting up. Try again in a moment.")

    /// Nil when the step succeeded for real; otherwise the result to show (cancelled, refused, failed, simulated).
    private static func unfinished(_ outcome: StepOutcome) -> Result? {
        switch outcome {
        case .succeeded: return nil
#if HOUSEKEEPER_DEV
        case .simulated(let line):
            let command = line.hasPrefix("Simulated: ") ? String(line.dropFirst("Simulated: ".count)) : line
            return Result(succeeded: true, title: "Simulated", detail: "Development root, so nothing ran: \(command)")
#endif
        case .cancelled: return Result(succeeded: false, title: "Cancelled", detail: "Nothing ran: the password prompt was cancelled.")
        case .blocked(let reason): return Result(succeeded: false, title: "Didn't run", detail: reason)
        case .failed(let reason): return Result(succeeded: false, title: "Didn't work", detail: reason)
        }
    }

    static func apps(_ count: Int) -> String { count == 1 ? "1 app" : "\(count) apps" }

    private static func names(_ apps: [MemoryApp]) -> String {
        ListFormatter.localizedString(byJoining: apps.map(\.name))
    }
}
