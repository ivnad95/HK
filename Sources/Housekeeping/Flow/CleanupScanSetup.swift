import AppKit
import HousekeepingCore

/// M18: what a Cleanup scan knows, built one way for Cleanup, Smart Care and the menu-bar clean, so all three agree on
/// what's found and what's ticked: the helper, Full Disk Access, the apps open right now and (M22) the ages and project
/// folders from Settings › Scanning.
enum CleanupScanSetup {
    static func options(roots: Roots, helper: HelperRoute, settings: CleanupSettings) async -> CleanupOptions {
        let openApps = await MainActor.run { openAppsNow() }
        // A quick read of a few protected files; under a development root it probes the fixture instead.
        async let fullDiskAccess = runBlocking { FullDiskAccess.check(roots).status == .granted }
        // M24: where the user is working right now (lsof, editor workspaces); nothing of it is ticked.
        async let work = workNow(roots: roots)
        return await CleanupOptions(privileged: helper.isAvailable, fullDiskAccess: fullDiskAccess, openApps: openApps,
                                    settings: settings, work: work)
    }

    /// Bundle IDs of running apps, read again right before moving (`OpenOwners.heldBack`).
    @MainActor static func openAppsNow() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    /// M24: the work-in-progress signals, read again right before moving (`WorkInProgress.heldBack`). `lsof` is
    /// read-only, so it may run during a scan; under a development root it still lists this Mac's processes,
    /// whose folders never match the fixture.
    static func workNow(roots: Roots) async -> WorkSignals {
        await WorkInProgress.snapshot(roots: roots, runner: ProcessCommandRunner())
    }

    /// M24b: what this user's processes have open, read right before moving (`OpenFiles.heldBack`). Act time only:
    /// too many and too short-lived for a scan.
    static func openFilesNow(timeout: Duration = OpenFiles.lsofTimeout) async -> OpenFileSet {
        await OpenFiles.snapshot(runner: ProcessCommandRunner(), timeout: timeout)
    }

    /// M24b review: right before moving the read may take longer than the sheet's; the user has already confirmed and
    /// the acting screen says "Checking what's open…". A read that still doesn't finish holds the owner-sensitive
    /// items back (`OpenFileSet.checked`).
    static let actTimeout: Duration = .seconds(8)

    /// Act time: open owner apps first (M18), then anything in a project being worked on (M24), then anything a
    /// process has open (M24b), each with its reason (`InUse`).
    @MainActor static func heldBack(_ items: [ScanItem], work: WorkSignals,
                                    open: OpenFileSet) -> [(item: ScanItem, reason: String)] {
        InUse.heldBack(items, openApps: openAppsNow(), work: work, open: open)
    }
}
