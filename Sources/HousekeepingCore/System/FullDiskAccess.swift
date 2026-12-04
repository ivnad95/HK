import Darwin
import Foundation

/// Whether macOS lets Housekeeper read places guarded by Full Disk Access.
public enum FullDiskAccessStatus: String, Sendable, Equatable, Codable {
    /// A protected place could be read.
    case granted
    /// macOS refused a protected place (EPERM, or EACCES in fixtures).
    case denied
    /// None of the probe places exist (or they are symlinks), so nothing can be said.
    case unknown
}

/// One place the probe reads, and what happened.
public struct FullDiskAccessProbe: Sendable, Equatable {
    public enum Kind: String, Sendable { case file, directory }

    public enum Outcome: Sendable, Equatable {
        case readable
        /// errno from `lstat`/`open`/listing: EPERM or EACCES.
        case denied(Int32)
        case missing
        /// A symlink, the wrong kind of item, or outside the root: never followed, says nothing.
        case skipped(String)
    }

    public let url: URL
    public let kind: Kind
    public var outcome: Outcome = .missing
}

/// Result of one silent check.
public struct FullDiskAccessReport: Sendable, Equatable {
    public let status: FullDiskAccessStatus
    public let probes: [FullDiskAccessProbe]
    public let checkedAt: Date
}

/// Silent Full Disk Access detection.
///
/// Rules:
/// - Read-only: each probe is `lstat` plus one `open` (files) or one directory listing; nothing is
///   created, written or kept open.
/// - Only places guarded by Full Disk Access **alone** are probed. Those fail quietly with EPERM.
///   Places that raise a consent prompt (Desktop, Documents, Downloads, other apps' containers,
///   iCloud Drive, removable or network volumes, Photos, Contacts, Calendars, Reminders) are never
///   touched; `promptProtected` lists them and tests check the probes stay clear of them.
/// - Every path comes from `Roots`, so fixtures (`HK_ROOT`) work; symlinks are never followed.
public enum FullDiskAccess {
    /// The probe places, most telling first. All are guarded by Full Disk Access and never prompt.
    public static func probes(_ roots: Roots) -> [FullDiskAccessProbe] {
        [
            FullDiskAccessProbe(url: roots.home("Library/Application Support/com.apple.TCC/TCC.db"), kind: .file),
            FullDiskAccessProbe(url: roots.home("Library/Safari"), kind: .directory),
            FullDiskAccessProbe(url: roots.path("/Library/Application Support/com.apple.TCC/TCC.db"), kind: .file),
        ]
    }

    /// Places whose access raises a consent prompt (or a per-app data prompt). Never probed.
    public static func promptProtected(_ roots: Roots) -> [URL] {
        ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Public",
         "Library/Containers", "Library/Group Containers", "Library/Mobile Documents",
         "Library/CloudStorage", "Library/Application Support/AddressBook", "Library/Calendars",
         "Library/Reminders", "Library/Photos"]
            .map { roots.home($0) }
            + [roots.path("/Volumes"), roots.path("/Network")]
    }

    /// Runs every probe and decides: any readable → granted; else any denied → denied; else unknown.
    /// A readable protected file is proof of access, while a refusal can have other causes, so a
    /// single success wins.
    public static func check(_ roots: Roots, now: Date = Date()) -> FullDiskAccessReport {
        let rootReal = PathUtils.realPath(roots.root.path) ?? roots.root.path
        let checked = probes(roots).map { probe in
            var probe = probe
            probe.outcome = run(probe, insideRoot: rootReal)
            return probe
        }
        return FullDiskAccessReport(status: decide(checked.map(\.outcome)), probes: checked, checkedAt: now)
    }

    static func decide(_ outcomes: [FullDiskAccessProbe.Outcome]) -> FullDiskAccessStatus {
        if outcomes.contains(.readable) { return .granted }
        if outcomes.contains(where: { if case .denied = $0 { true } else { false } }) { return .denied }
        return .unknown
    }

    static func run(_ probe: FullDiskAccessProbe, insideRoot rootReal: String) -> FullDiskAccessProbe.Outcome {
        // Resolve the parents (never the item itself) and stay inside the root.
        guard let location = PathUtils.location(probe.url.path) else {
            return parentOutcome(of: probe.url.path)
        }
        guard PathUtils.isInside(location, rootReal) else { return .skipped("outside the root") }
        var info = stat()
        guard lstat(location, &info) == 0 else { return outcome(errno) }
        switch (info.st_mode & S_IFMT, probe.kind) {
        case (S_IFLNK, _):
            return .skipped("symlink, not followed")
        case (S_IFREG, .file):
            let fd = open(location, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return outcome(errno) }
            close(fd)
            return .readable
        case (S_IFDIR, .directory):
            switch DirectoryListing.list(URL(fileURLWithPath: location, isDirectory: true)) {
            case .success: return .readable
            case .failure(let error): return outcome(error.code.rawValue)
            }
        default:
            return .skipped("not a \(probe.kind.rawValue)")
        }
    }

    /// `realpath` of the parent failed: tell a refused parent apart from a missing one.
    private static func parentOutcome(of path: String) -> FullDiskAccessProbe.Outcome {
        var parent = (PathUtils.normalize(path) as NSString).deletingLastPathComponent
        while !parent.isEmpty && parent != "/" {
            let error = PathUtils.lstatError(parent)
            if error == 0 {
                // The deepest existing ancestor: can we look inside it?
                return access(parent, X_OK) == 0 ? .missing : outcome(errno)
            }
            parent = (parent as NSString).deletingLastPathComponent
        }
        return .missing
    }

    private static func outcome(_ code: Int32) -> FullDiskAccessProbe.Outcome {
        if PathUtils.isPermissionError(code) { return .denied(code) }
        if code == ENOENT || code == ENOTDIR { return .missing }
        if code == ELOOP { return .skipped("symlink, not followed") }
        return .skipped(String(cString: strerror(code)))
    }
}

/// Local-only status of the optional post-scan Pro suggestion.
public enum ProDiscoveryStatus: String, Codable, Equatable, Sendable {
    case available
    case dismissed
}

/// First-run state kept in the app data folder (through `Roots`, so fixtures stay separate).
public struct OnboardingState: Codable, Equatable, Sendable {
    /// The user closed the Full Disk Access reminder.
    public var fullDiskAccessReminderDismissed = false

    /// Nil before the first completed interactive scan (including existing onboarding files).
    public private(set) var proDiscovery: ProDiscoveryStatus?

    public init(fullDiskAccessReminderDismissed: Bool = false) {
        self.fullDiskAccessReminderDismissed = fullDiskAccessReminderDismissed
    }

    public mutating func recordFirstScanForProDiscovery() {
        if proDiscovery == nil { proDiscovery = .available }
    }

    public mutating func dismissProDiscovery() {
        proDiscovery = .dismissed
    }
}

/// Loads and saves `OnboardingState` as `onboarding.json`. A corrupt file is moved aside and reported.
/// The file is read on first use or `preload()`, not when the store is created at launch (M26).
public final class OnboardingStore: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()
    /// Nil until the file has been read.
    private var loaded: OnboardingState?
    private var error: String?
    private var readBlocked = false

    public init(roots: Roots) {
        url = roots.appData.appendingPathComponent("onboarding.json")
    }

    public var state: OnboardingState { lock.withLock { stateLoadingIfNeeded() } }
    /// A read or write problem. Doesn't read the file itself.
    public var lastError: String? { lock.withLock { error } }

    /// Reads the file now (any thread).
    public func preload() { lock.withLock { _ = stateLoadingIfNeeded() } }

    public func update(_ change: (inout OnboardingState) -> Void) {
        lock.withLock {
            var current = stateLoadingIfNeeded()
            change(&current)
            loaded = current
            guard !readBlocked else { return }
            do {
                try JSONFile.save(current, to: url)
                error = nil
            } catch {
                self.error = "Couldn't save \(url.lastPathComponent): \(error.localizedDescription)"
                coreLog.error("\(self.error ?? "", privacy: .public)")
            }
        }
    }

    /// Caller holds the lock. The first call decodes the file.
    private func stateLoadingIfNeeded() -> OnboardingState {
        if let loaded { return loaded }
        let result = JSONFile.load(OnboardingState.self, from: url)
        let state = result.value ?? OnboardingState()
        loaded = state
        readBlocked = result.unreadableOriginal
        if let problem = result.error { error = problem }
        return state
    }
}
