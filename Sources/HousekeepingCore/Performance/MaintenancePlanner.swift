import Darwin
import Foundation

/// Read-only facts the maintenance tasks need before they can be offered.
public struct MaintenanceEstimates: Sendable, Equatable {
    /// Space macOS reports it could free (important-usage capacity minus available capacity).
    public var purgeableBytes: Int64?
    /// Local Time Machine snapshot names on the startup disk.
    public var snapshots: [String] = []
    public var snapshotsNote: String?
    /// Mail's message index database (newest `V*` folder), if found.
    public var mailIndex: URL?
    public var mailIndexBytes: Int64 = 0
    public var mailNeedsFullDiskAccess = false

    public init() {}
}

/// A task as the list shows it: explanation, estimate, availability and last run.
public struct MaintenanceTaskState: Sendable, Identifiable {
    public var id: MaintenanceTaskID { info.id }
    public let info: MaintenanceTaskInfo
    public var estimate: String?
    /// Why the task can't run right now (nil = available).
    public var unavailable: String?
    public var needsFullDiskAccess = false
    public var lastRun: Date?
}

public enum MaintenancePlanner {
    static let mailBundleID = "com.apple.mail"
    /// "As much as possible" for snapshot thinning (1 PB).
    static let thinEverything: Int64 = 1_000_000_000_000_000

    // MARK: Read-only estimates

    public static func estimates(roots: Roots, runner: any CommandRunning) async -> MaintenanceEstimates {
        var result = MaintenanceEstimates()
        result.purgeableBytes = purgeable(at: roots.root)
        let snapshotOutput = try? await runner.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"])
        if let snapshotOutput, snapshotOutput.succeeded {
            result.snapshots = parseSnapshots(snapshotOutput.stdout)
        } else {
            result.snapshotsNote = snapshotOutput?.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? "Couldn't list local snapshots."
        }
        locateMailIndex(roots: roots, into: &result)
        return result
    }

    static func purgeable(at url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              let important = values.volumeAvailableCapacityForImportantUsage,
              let available = values.volumeAvailableCapacity else { return nil }
        return max(0, important - Int64(available))
    }

    /// `tmutil listlocalsnapshots /` → snapshot names (header and blank lines dropped).
    public static func parseSnapshots(_ output: String) -> [String] {
        output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("Snapshots for") }
            .map { $0.replacingOccurrences(of: " (dataless)", with: "") }
    }

    /// Finds `~/Library/Mail/V<n>/MailData/Envelope Index` in the newest V folder (read-only).
    static func locateMailIndex(roots: Roots, into result: inout MaintenanceEstimates) {
        let mailRoot = roots.home("Library/Mail")
        switch DirectoryListing.list(mailRoot) {
        case .failure(let error) where error.code == .EACCES || error.code == .EPERM:
            result.mailNeedsFullDiskAccess = true
        case .failure:
            return
        case .success(let entries):
            let versions = entries.filter { $0.isDirectory && $0.name.hasPrefix("V") && Int($0.name.dropFirst()) != nil }
                .sorted { Int($0.name.dropFirst())! > Int($1.name.dropFirst())! }
            for version in versions {
                let index = version.url.appendingPathComponent("MailData/Envelope Index")
                let error = PathUtils.lstatError(index.path)
                if PathUtils.isPermissionError(error) { result.mailNeedsFullDiskAccess = true; return }
                guard error == 0 else { continue }
                result.mailIndex = index
                result.mailIndexBytes = ["", "-wal", "-shm"].reduce(Int64(0)) { sum, suffix in
                    sum + FileWalker().measure(URL(fileURLWithPath: index.path + suffix)).allocated
                }
                return
            }
        }
    }

    // MARK: Commands (run only after confirmation, see MaintenanceRunner)

    public static func steps(for task: MaintenanceTaskID, estimates: MaintenanceEstimates,
                             uid: uid_t = getuid()) -> [SystemStep] {
        switch task {
        case .flushDNS:
            return [.admin([SystemCommand("/usr/bin/dscacheutil", ["-flushcache"]),
                            SystemCommand("/usr/bin/killall", ["-HUP", "mDNSResponder"])])]
        case .freeMemory:
            return [.admin([SystemCommand("/usr/sbin/purge", [])])]
        case .freePurgeable:
            guard let bytes = estimates.purgeableBytes, bytes > 0 else { return [] }
            return [.user(SystemCommand("/usr/bin/tmutil", ["thinlocalsnapshots", "/", String(bytes), "4"]))]
        case .reindexSpotlight:
            return [.admin([SystemCommand("/usr/bin/mdutil", ["-E", "/"])])]
        case .resetHomePermissions:
            return [.admin([SystemCommand("/usr/sbin/diskutil", ["resetUserPermissions", "/", String(uid)])])]
        case .speedUpMail:
            guard let index = estimates.mailIndex else { return [] }
            return [.user(SystemCommand("/usr/bin/sqlite3", [index.path, "VACUUM;"]))]
        case .thinSnapshots:
            guard !estimates.snapshots.isEmpty else { return [] }
            return [.user(SystemCommand("/usr/bin/tmutil", ["thinlocalsnapshots", "/", String(thinEverything), "4"]))]
        }
    }

    public static func states(estimates: MaintenanceEstimates, store: MaintenanceStore) -> [MaintenanceTaskState] {
        MaintenanceCatalog.all.map { info in
            var state = MaintenanceTaskState(info: info, lastRun: store.lastRun(info.id))
            switch info.id {
            case .freePurgeable:
                if let bytes = estimates.purgeableBytes, bytes > 0 {
                    state.estimate = "About \(format(bytes)) purgeable"
                } else {
                    state.unavailable = estimates.purgeableBytes == nil
                        ? "macOS didn't report purgeable space." : "macOS reports no purgeable space right now."
                }
            case .thinSnapshots:
                if estimates.snapshots.isEmpty {
                    state.unavailable = estimates.snapshotsNote ?? "There are no local snapshots on this Mac."
                } else {
                    state.estimate = estimates.snapshots.count == 1 ? "1 local snapshot" : "\(estimates.snapshots.count) local snapshots"
                }
            case .speedUpMail:
                if estimates.mailNeedsFullDiskAccess {
                    state.needsFullDiskAccess = true
                    state.unavailable = "Needs Full Disk Access to reach Mail's data."
                } else if estimates.mailIndex == nil {
                    state.unavailable = "Mail isn't set up on this Mac."
                } else {
                    state.estimate = "Index is \(format(estimates.mailIndexBytes))"
                }
            case .flushDNS, .freeMemory, .reindexSpotlight, .resetHomePermissions:
                break
            }
            return state
        }
    }

    static func format(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

/// Runs one confirmed maintenance task and records its last-run date on success.
public struct MaintenanceRunner: Sendable {
    public let changer: SystemChanger
    public let store: MaintenanceStore

    public init(changer: SystemChanger, store: MaintenanceStore) {
        self.changer = changer
        self.store = store
    }

    /// - Parameter runningBundleIDs: asked right before running, so a Mail launched after the
    ///   confirmation still blocks the vacuum.
    public func run(_ task: MaintenanceTaskID, estimates: MaintenanceEstimates, confirmed: UserConfirmation,
                    runningBundleIDs: @Sendable () async -> Set<String>) async -> StepOutcome {
        let steps = MaintenancePlanner.steps(for: task, estimates: estimates)
        guard !steps.isEmpty else { return .blocked("Nothing to do right now.") }
        if task == .speedUpMail, await runningBundleIDs().contains(MaintenancePlanner.mailBundleID) {
            return .blocked("Mail is open. Quit Mail, then run this again.")
        }
        var last = StepOutcome.succeeded("")
        for step in steps {
            last = await changer.perform(step, confirmed: confirmed)
            guard last.isSuccess else { return last }
        }
        store.recordRun(task)
        return last
    }
}
