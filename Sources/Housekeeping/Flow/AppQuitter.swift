import AppKit
import HousekeepingCore
import os

/// M18: asks apps to quit, like choosing Quit from their menu (they can ask to save first, or say no), then waits a
/// moment for them to close. Only ever from a click in a confirmation sheet; never forced. Development builds under a
/// fixture root quit nothing.
@MainActor
enum AppQuitter {
    private static let log = Logger(subsystem: "app.housekeeping", category: "quit")

    /// Returns the bundle IDs that are still open after `timeout`.
    static func quit(bundleIDs: [String], timeout: Duration = .seconds(8)) async -> [String] {
#if HOUSEKEEPER_DEV
        if Roots.fromEnvironment().isOverridden {
            log.notice("quit refused under the development root: \(bundleIDs.joined(separator: ", "), privacy: .public)")
            return bundleIDs
        }
#endif
        let never = MemoryApps.excludedBundleIDs.union([Bundle.main.bundleIdentifier ?? ""].filter { !$0.isEmpty })
            .map { $0.lowercased() }
        var asked: [NSRunningApplication] = []
        for id in bundleIDs where !never.contains(id.lowercased()) {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id)
            where app.activationPolicy == .regular && !app.isTerminated && app.processIdentifier != getpid() {
                log.notice("asking \(id, privacy: .public) to quit before moving its caches (user click)")
                if app.terminate() { asked.append(app) }
            }
        }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline, asked.contains(where: { !$0.isTerminated }) {
            try? await Task.sleep(for: .milliseconds(250))
        }
        return bundleIDs.filter { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { !$0.isTerminated }
        }
    }
}
