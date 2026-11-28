import Foundation

public struct PerformanceReport: Sendable {
    public var estimates: MaintenanceEstimates
    public var launchItems: LaunchItemsReport
    public let startedAt: Date
    public let finishedAt: Date
}

/// Read-only Performance scan: maintenance estimates and launchd items, concurrently.
/// Login items are read separately (`LoginItemsReader`), because sfltool alone takes ~2 s.
public struct PerformanceScanner: Sendable {
    public let roots: Roots
    public let runner: any CommandRunning
    public let ignore: [IgnoreRule]

    public init(roots: Roots, runner: any CommandRunning, ignore: [IgnoreRule] = []) {
        self.roots = roots
        self.runner = runner
        self.ignore = ignore
    }

    public func scan(progress: ScanProgress = ScanProgress()) async -> PerformanceReport {
        let started = Date()
        let roots = roots
        let runner = runner
        progress.record(path: roots.path("/Library/LaunchDaemons").path, items: 0)
        async let estimates = MaintenancePlanner.estimates(roots: roots, runner: runner)
        let apps = await runBlocking { AppIndex.scan(roots) }
        progress.record(path: roots.home("Library/LaunchAgents").path, items: apps.apps.count)
        let launch = await LaunchItemScanner(roots: roots, runner: runner, ignore: ignore).scan(apps: apps)
        progress.record(path: roots.home("Library/Mail").path, items: launch.items.count)
        return PerformanceReport(estimates: await estimates, launchItems: launch, startedAt: started, finishedAt: Date())
    }
}
