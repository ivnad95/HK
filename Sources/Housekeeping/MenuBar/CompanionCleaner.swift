import HousekeepingCore
import os
import SwiftUI

/// The menu-bar Clean: runs the Cleanup scan in place, shows the safe junk, asks for confirmation inside the
/// window, moves only `safe && selected` items through `TrashService` (module Cleanup, one History batch) and
/// offers Undo. The steps live in Core (`QuickClean`), so nothing can move without the confirmation step.
@MainActor @Observable
final class CompanionCleaner {
    private(set) var clean = QuickClean()
    private(set) var itemsVisited = 0
    /// When the current step started; a stale scan is dropped when the window reopens.
    private(set) var phaseDate = Date()

    @ObservationIgnored private let roots: Roots
    @ObservationIgnored private let trash: TrashService
    @ObservationIgnored private let history: HistoryStore
    @ObservationIgnored private let settingsStore: SettingsStore
    @ObservationIgnored weak var companion: CompanionModel?
    @ObservationIgnored private var progress: ScanProgress?
    @ObservationIgnored private var scanID = UUID()
    private static let log = Logger(subsystem: "app.housekeeping", category: "companion")

    /// Found junk older than this is scanned again rather than cleaned from a stale list.
    static let staleAfter: TimeInterval = 5 * 60

    init(roots: Roots, trash: TrashService, history: HistoryStore, settingsStore: SettingsStore) {
        self.roots = roots
        self.trash = trash
        self.history = history
        self.settingsStore = settingsStore
    }

    var phase: QuickClean.Phase { clean.phase }

    private func update(_ change: (inout QuickClean) -> Void) {
        change(&clean)
        phaseDate = Date()
    }

    /// The window opened: forget a scan result that's gone stale (Undo results stay).
    func windowOpened() {
        switch clean.phase {
        case .found, .confirming:
            if Date().timeIntervalSince(phaseDate) > Self.staleAfter { update { $0 = QuickClean() } }
        default:
            break
        }
    }

    // MARK: Scan (read-only)

    func scan() {
        guard clean.startScan() else { return }
        phaseDate = Date()
        let progress = ScanProgress()
        let id = UUID()
        self.progress = progress
        scanID = id
        itemsVisited = 0
        let roots = roots
        let ignore = settingsStore.settings.ignoreRules
        let cleanupSettings = settingsStore.settings.cleanup
        let helper = trash.helper
        Task {
            // M18: the same options as Cleanup and Smart Care (helper, Full Disk Access, open apps).
            let scanner = CleanupScanner(roots: roots, ignore: ignore,
                                         options: await CleanupScanSetup.options(roots: roots, helper: helper,
                                                                                 settings: cleanupSettings),
                                         skipping: CleanupScanner.reviewOnlySlow)
            let poller = Task { @MainActor in
                while !Task.isCancelled {
                    self.itemsVisited = progress.itemsVisited
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
            let started = Date()
            let result = await scanner.scan(progress: progress)
            poller.cancel()
            guard scanID == id else { return } // cancelled and replaced
            itemsVisited = progress.itemsVisited
            Self.log.notice("menu-bar clean scan: \(result.allItems.count) items in \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")
            update { $0.finishScan(result) }
            Announce.post("Scan finished")
        }
    }

    func cancelScan() {
        progress?.cancel()
        scanID = UUID()
        update { $0.cancelScan() }
    }

    // MARK: Confirm and act

    func requestClean() { update { _ = $0.requestConfirmation() } }
    func cancelConfirmation() { update { $0.cancelConfirmation() } }

    /// The confirmation's "Move to Trash" button. The only way anything moves.
    func confirm() {
        var token: ConfirmedQuickClean?
        update { token = $0.confirm() }
        guard let confirmed = token else { return }
        let trash = trash
        let history = history
        Self.log.notice("menu-bar clean confirmed: \(confirmed.plan.count) items")
        Task {
            let openApps = CleanupScanSetup.openAppsNow()
            async let work = CleanupScanSetup.workNow(roots: roots) // M24
            async let open = CleanupScanSetup.openFilesNow(timeout: CleanupScanSetup.actTimeout) // M24b
            let (signals, openFiles) = await (work, open)
            let outcome = await runBlocking {
                QuickCleanAction.perform(confirmed, trash: trash, history: history, openApps: openApps, work: signals,
                                         open: openFiles)
            }
            update { $0.finishCleaning(outcome) }
            Announce.moved(outcome)
            if !outcome.moved.isEmpty { FeedbackSound.play(.movedToTrash) }
            let moved = Set(outcome.moved.map(\.original))
            // Keep open Cleanup and Smart Care results in the main window honest: those items are in the Trash now.
            for module in [ModuleID.cleanup, .smartCare] {
                companion?.hostModel?.flow(module)?.drop { moved.contains($0.url.path) }
            }
            await companion?.refresh(remeasureTrash: true)
        }
    }

    func undo() {
        var started: QuickCleanReceipt?
        update { started = $0.startUndo() }
        guard let receipt = started else { return }
        let trash = trash
        let history = history
        Task {
            let outcome = await runBlocking { QuickCleanAction.undo(receipt, trash: trash, history: history) }
            update { $0.finishUndo(outcome) }
            Announce.putBack(outcome)
            if !outcome.restored.isEmpty { FeedbackSound.play(.putBack) }
            await companion?.refresh(remeasureTrash: true)
        }
    }

    func done() { update { $0.reset() } }

    var ledgerError: String? { trash.ledger.lastError }
}
