import Darwin
import Foundation

/// A third-party launchd job found in one of the three launchd folders.
public struct LaunchItem: Identifiable, Sendable, Hashable {
    public var id: String { plistURL.path }
    public let plistURL: URL
    /// The launchd folder; the path guard keeps Remove inside it.
    public let allowedRoot: URL
    public let kind: LaunchItemKind
    public let label: String
    public let target: LaunchTarget
    public let targetExists: Bool
    public let signing: SigningVerdict
    public let runAtLoad: Bool
    public let keepAlive: Bool
    public var isDisabled: Bool
    public var isLoaded: Bool
    public var pid: Int?
    public let ownerName: String?
    /// Set when the plist can't be read; such items can still be removed.
    public let problem: String?
    public let usesAppleStyleName: Bool
    /// Only your own agents can go to the Trash (the other folders are root-owned).
    public let canRemove: Bool

    /// Runs code that nobody has signed (an empty job or one inside an app bundle runs nothing we can judge).
    public var isUnsigned: Bool {
        switch target {
        case .none, .insideApp: false
        default: signing.isFlagged
        }
    }

    /// v1's replacement for malware scanning: unsigned targets (and Apple look-alike names) are flagged.
    public var isFlagged: Bool { isUnsigned || usesAppleStyleName }
}

public struct LaunchItemsReport: Sendable {
    public var items: [LaunchItem] = []
    /// Apple's own jobs found (and deliberately not listed).
    public var hiddenAppleCount = 0
    public var deniedFolders: [LaunchItemKind] = []
    /// launchd status couldn't be read (loaded / disabled columns may be missing).
    public var statusNote: String?
    public init() {}
}

/// Read-only scan of `~/Library/LaunchAgents`, `/Library/LaunchAgents` and `/Library/LaunchDaemons`.
/// `/System` folders are never read; Apple-signed jobs are never listed.
public struct LaunchItemScanner: Sendable {
    public let roots: Roots
    public let runner: any CommandRunning
    public let ignore: [IgnoreRule]
    public let pathGuard: PathGuard
    public let uid: uid_t

    public init(roots: Roots, runner: any CommandRunning, ignore: [IgnoreRule] = [], uid: uid_t = getuid()) {
        self.roots = roots
        self.runner = runner
        self.ignore = ignore
        self.pathGuard = PathGuard(roots: roots)
        self.uid = uid
    }

    struct Candidate: Sendable {
        let url: URL
        let root: URL
        let kind: LaunchItemKind
    }

    public func scan(apps: AppIndex) async -> LaunchItemsReport {
        async let status = launchdStatus()
        var report = LaunchItemsReport()
        var candidates: [Candidate] = []
        for kind in LaunchItemKind.allCases {
            let folder = kind.url(in: roots)
            switch DirectoryListing.list(folder) {
            case .success(let entries):
                for entry in entries where !entry.isDirectory && entry.name.hasSuffix(".plist")
                    && !ignore.excludes(module: .performance, path: entry.url.path, ownerBundleID: nil) {
                    candidates.append(Candidate(url: entry.url, root: folder, kind: kind))
                }
            case .failure(let error) where error.code == .EACCES || error.code == .EPERM:
                report.deniedFolders.append(kind)
            case .failure:
                continue
            }
        }
        let found = candidates
        let built = await runBlocking { [self] in build(found, apps: apps) }
        let (states, note) = await status
        report.statusNote = note
        for item in built {
            guard var item else { report.hiddenAppleCount += 1; continue }
            let domain = item.kind == .daemon ? states.system : states.gui
            if let override = domain.disabled[item.label] { item.isDisabled = override }
            if let pid = domain.services[item.label] {
                item.isLoaded = true
                item.pid = pid > 0 ? pid : nil
            }
            report.items.append(item)
        }
        report.items.sort {
            if $0.isFlagged != $1.isFlagged { return $0.isFlagged }
            return $0.label.localizedStandardCompare($1.label) == .orderedAscending
        }
        return report
    }

    /// Parses and signature-checks every plist in parallel. nil = Apple's own item (not listed).
    func build(_ candidates: [Candidate], apps: AppIndex) -> [LaunchItem?] {
        let results = LaunchItemSlots<LaunchItem?>(count: candidates.count)
        DispatchQueue.concurrentPerform(iterations: candidates.count) { index in
            results.set(index, item(for: candidates[index], apps: apps))
        }
        return results.values
    }

    func item(for candidate: Candidate, apps: AppIndex) -> LaunchItem? {
        let name = String(candidate.url.lastPathComponent.dropLast(6))
        let removable = candidate.kind == .userAgent && pathGuard.allows(candidate.url, within: candidate.root)
        guard let data = try? Data(contentsOf: candidate.url), let plist = LaunchPlist.parse(data) else {
            return LaunchItem(plistURL: candidate.url, allowedRoot: candidate.root, kind: candidate.kind, label: name,
                              target: .none, targetExists: false, signing: .notApplicable, runAtLoad: false,
                              keepAlive: false, isDisabled: false, isLoaded: false, pid: nil,
                              ownerName: apps.owner(forFolderName: name)?.name, problem: "This file can't be read as a launchd job.",
                              usesAppleStyleName: false, canRemove: removable)
        }
        let label = plist.label ?? name
        let target = plist.target
        let signing: SigningVerdict
        var exists = false
        if let path = target.checkedPath {
            if LaunchItemRules.isSystemPath(path) { return nil } // macOS's own program: never listed
            let mapped = roots.mapped(path)
            exists = PathUtils.lstatError(mapped.path) == 0
            signing = exists ? SigningCheck.check(mapped) : .missing
        } else {
            signing = .notApplicable
        }
        if LaunchItemRules.isAppleItem(target: target, signing: signing) { return nil }
        return LaunchItem(plistURL: candidate.url, allowedRoot: candidate.root, kind: candidate.kind, label: label,
                          target: target, targetExists: exists, signing: signing, runAtLoad: plist.runAtLoad,
                          keepAlive: plist.keepAlive, isDisabled: plist.disabledKey, isLoaded: false, pid: nil,
                          ownerName: owner(label: label, plist: plist, target: target, apps: apps), problem: nil,
                          usesAppleStyleName: LaunchItemRules.usesAppleStyleName(label), canRemove: removable)
    }

    func owner(label: String, plist: LaunchPlist, target: LaunchTarget, apps: AppIndex) -> String? {
        for id in plist.associatedBundleIDs { if let app = apps.app(bundleID: id) { return app.name } }
        if let path = target.checkedPath, let range = path.range(of: ".app/") {
            return ((String(path[..<range.lowerBound])) as NSString).lastPathComponent
        }
        guard let owner = apps.owner(forFolderName: label), owner.name != AppIndex.macOSOwner else { return nil }
        return owner.name
    }

    struct DomainState: Sendable {
        var disabled: [String: Bool] = [:]
        var services: [String: Int] = [:]
    }

    /// Read-only launchd state for the user's GUI domain and the system domain.
    func launchdStatus() async -> ((gui: DomainState, system: DomainState), String?) {
        let gui = "gui/\(uid)"
        async let guiDisabled = read(["print-disabled", gui])
        async let guiServices = read(["print", gui])
        async let systemDisabled = read(["print-disabled", "system"])
        async let systemServices = read(["print", "system"])
        let outputs = await [guiDisabled, guiServices, systemDisabled, systemServices]
        let failed = outputs.contains { $0 == nil }
        let state = (gui: DomainState(disabled: LaunchctlOutput.disabled(outputs[0] ?? ""),
                                      services: LaunchctlOutput.services(outputs[1] ?? "")),
                     system: DomainState(disabled: LaunchctlOutput.disabled(outputs[2] ?? ""),
                                         services: LaunchctlOutput.services(outputs[3] ?? "")))
        return (state, failed ? "Some launchd status couldn't be read, so On/Off may be incomplete." : nil)
    }

    private func read(_ arguments: [String]) async -> String? {
        guard let result = try? await runner.run("/bin/launchctl", arguments), result.succeeded else { return nil }
        return result.stdout
    }
}

/// Fixed-size, lock-protected result slots for `concurrentPerform`.
final class LaunchItemSlots<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [T?]

    init(count: Int) { storage = Array(repeating: nil, count: count) }

    func set(_ index: Int, _ value: T) { lock.withLock { storage[index] = value } }

    var values: [T] { lock.withLock { storage.map { $0! } } }
}
