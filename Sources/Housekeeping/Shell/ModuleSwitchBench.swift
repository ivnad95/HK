#if HOUSEKEEPER_DEV
import Foundation
import HousekeepingCore
import os

/// B10 (M26 D7), development builds only: logs each sidebar switch (`selectedModule` changes) in the `motion`
/// category. Visited modules now stay mounted, so there is no `onDisappear` to time the switch against;
/// `HK_SWITCH_BENCH=1` still drives six switches after launch, three into new modules and three back into seen ones.
@MainActor
enum ModuleSwitchBench {
    static let log = Logger(subsystem: "app.housekeeping", category: "motion")

    static let isDriving = ProcessInfo.processInfo.environment["HK_SWITCH_BENCH"] == "1"

    static func switched(from old: ModuleID, to new: ModuleID) {
        log.notice("module switch \(old.rawValue, privacy: .public) -> \(new.rawValue, privacy: .public)")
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
