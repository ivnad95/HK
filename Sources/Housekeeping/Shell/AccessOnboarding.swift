import HousekeepingCore
import os
import SwiftUI

/// Full Disk Access onboarding: a silent check at launch and whenever the app becomes active,
/// a reminder the user can dismiss, and "Check Again". It never blocks or delays a scan.
@MainActor @Observable
final class AccessOnboarding {
    private static let log = Logger(subsystem: "app.housekeeping", category: "access")

    private(set) var status: FullDiskAccessStatus = .unknown
    private(set) var report: FullDiskAccessReport?
    private(set) var isChecking = false
    /// A "Check Again" click found access still off (macOS may need the app reopened).
    private(set) var stillOffAfterCheck = false
    /// Access turned on while Housekeeper was open; shown briefly as a success note.
    private(set) var justGranted = false
    /// Set by `dismiss()` / `restore()` this session; before that the saved choice, read from `onboarding.json`
    /// on first use rather than at launch (M26). Only consulted once a check reported "denied".
    var dismissed: Bool { dismissedThisSession ?? store.state.fullDiskAccessReminderDismissed }
    private var dismissedThisSession: Bool?

    private let roots: Roots
    let store: OnboardingStore
    private var hideGranted: Task<Void, Never>?

    init(roots: Roots) {
        self.roots = roots
        store = OnboardingStore(roots: roots)
    }

    /// The reminder shows only when macOS clearly refused (never for "unknown") and it wasn't closed.
    var showsReminder: Bool {
#if APP_STORE
        false
#else
        status == .denied && !dismissed
#endif
    }

    var storageError: String? { store.lastError }

    /// Runs the probe off the main thread (a few `open` calls, about 5 ms). A click holds the working state for at
    /// least 400 ms so the spinner reads as a check, not a flicker (M25); silent checks don't wait.
    func check(userInitiated: Bool = false) {
        guard !isChecking else { return }
        isChecking = true
        let roots = roots
        Task {
            let started = ContinuousClock.now
            let report = await runBlocking { FullDiskAccess.check(roots) }
            let remaining = Self.minimumVisibleCheck - started.duration(to: .now)
            if userInitiated, remaining > .zero { try? await Task.sleep(for: remaining) }
            apply(report, userInitiated: userInitiated)
        }
    }

    static let minimumVisibleCheck: Duration = .milliseconds(400)

    func apply(_ report: FullDiskAccessReport, userInitiated: Bool) {
        let previous = status
        status = report.status
        self.report = report
        isChecking = false
        stillOffAfterCheck = userInitiated && report.status == .denied
        if previous != report.status {
            let detail = report.probes.map { "\($0.url.lastPathComponent)=\($0.outcome)" }.joined(separator: ", ")
            Self.log.notice("full disk access: \(report.status.rawValue, privacy: .public) (\(detail, privacy: .public))")
        }
        if previous == .denied && report.status == .granted { showGranted() }
    }

    func dismiss() {
        dismissedThisSession = true
        store.update { $0.fullDiskAccessReminderDismissed = true }
    }

    /// Settings › General can bring the reminder back.
    func restore() {
        dismissedThisSession = false
        store.update { $0.fullDiskAccessReminderDismissed = false }
    }

    func hideGrantedNote() {
        hideGranted?.cancel()
        justGranted = false
    }

    private func showGranted() {
        justGranted = true
        Announce.post("Full Disk Access is on. Scan again to include protected places.")
        hideGranted?.cancel()
        hideGranted = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            justGranted = false
        }
    }
}
