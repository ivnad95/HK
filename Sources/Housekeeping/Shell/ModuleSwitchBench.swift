#if HOUSEKEEPER_DEV
import Foundation
import HousekeepingCore
import os

/// B10 (M26 D7), development builds only: the time from a sidebar switch (`selectedModule` changes) to the moment
/// the outgoing module tree is gone (its `onDisappear`). `HK_SWITCH_BENCH=1` also drives six switches after launch,
/// three into modules not seen yet and three back into seen ones, and logs each in the `motion` category.
@MainActor
enum ModuleSwitchBench {
    static let log = Logger(subsystem: "app.housekeeping", category: "motion")
    private static var started: ContinuousClock.Instant?
    private static var outgoing: ModuleID?

    static let isDriving = ProcessInfo.processInfo.environment["HK_SWITCH_BENCH"] == "1"

    static func switched(from old: ModuleID, to new: ModuleID) {
        started = .now
        outgoing = old
        log.notice("module switch \(old.rawValue, privacy: .public) -> \(new.rawValue, privacy: .public)")
    }

    static func treeGone(_ module: ModuleID) {
        guard let started, outgoing == module else { return }
        let milliseconds = started.duration(to: .now) / .milliseconds(1)
        log.notice("module switch: \(module.rawValue, privacy: .public) gone after \(milliseconds, format: .fixed(precision: 1), privacy: .public) ms")
        Self.started = nil
        outgoing = nil
    }

    /// Cleanup is on screen at launch; the first three go somewhere new, the last three return.
    static func drive(_ model: AppModel) async {
        guard isDriving else { return }
        try? await Task.sleep(for: .seconds(3))
        for module in [ModuleID.smartCare, .performance, .protection, .smartCare, .cleanup, .performance] {
            model.navigate(to: .module(module))
            try? await Task.sleep(for: .milliseconds(1500))
        }
        log.notice("module switch bench done")
    }
}
#endif
