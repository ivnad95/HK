import Foundation

/// A per-module exclusion: everything under a path, or one item / owner bundle ID.
public struct IgnoreRule: Codable, Hashable, Sendable, Identifiable {
    public enum Target: Codable, Hashable, Sendable {
        case pathPrefix(String)
        case itemID(String)
    }

    public var id: String {
        switch target {
        case .pathPrefix(let path): "\(module.rawValue):path:\(path)"
        case .itemID(let item): "\(module.rawValue):item:\(item)"
        }
    }

    public var module: ModuleID
    public var target: Target

    public init(module: ModuleID, target: Target) {
        self.module = module
        self.target = target
    }

    public func matches(module: ModuleID, path: String, ownerBundleID: String?) -> Bool {
        guard module == self.module else { return false }
        switch target {
        case .pathPrefix(let prefix):
            return PathUtils.isInside(PathUtils.normalize(path), PathUtils.normalize(prefix), caseInsensitive: true)
        case .itemID(let item):
            return item == path || (ownerBundleID.map { $0.caseInsensitiveCompare(item) == .orderedSame } ?? false)
        }
    }
}

extension Array where Element == IgnoreRule {
    public func excludes(module: ModuleID, path: String, ownerBundleID: String?) -> Bool {
        contains { $0.matches(module: module, path: path, ownerBundleID: ownerBundleID) }
    }
}

/// User settings (§2.9). Grows with later milestones; unknown keys decode to defaults.
public struct AppSettings: Codable, Equatable, Sendable {
    public var ignoreRules: [IgnoreRule] = []
    public var reduceMotion = false
    public var playSounds = true
    /// Applications (M4): watch the Trash while Housekeeper runs and offer to review an app's
    /// leftovers when it's moved there. Off by default; never acts on its own.
    public var offerLeftoversOnTrash = false
    /// M6: Smart Care parts (Settings › Scanning) and when it last ran (for the weekly reminder).
    public var smartCareParts: Set<SmartCarePart> = Set(SmartCarePart.allCases)
    public var lastSmartCare: Date?
    /// M6: notifications, menu-bar companion and the Dock icon (Settings › Notifications / Menu / General).
    public var notifications = NotificationSettings()
    public var menuBar = MenuBarSettings()
    public var showDockIcon = true
    /// M8: Finder integration (Services) and update checks (link out only).
    public var finderIntegration = true
    public var autoCheckUpdates = false
    public var lastUpdateCheck: Date?
    /// M11: the sidebar's chevron button. On, the sidebar keeps its labels everywhere; off, it collapses to icons
    /// while reviewing.
    public var keepSidebarExpanded = false
    /// M22: Cleanup's ages and project folders (Settings › Scanning).
    public var cleanup = CleanupSettings()

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ignoreRules = try container.decodeIfPresent([IgnoreRule].self, forKey: .ignoreRules) ?? []
        reduceMotion = try container.decodeIfPresent(Bool.self, forKey: .reduceMotion) ?? false
        playSounds = try container.decodeIfPresent(Bool.self, forKey: .playSounds) ?? true
        offerLeftoversOnTrash = try container.decodeIfPresent(Bool.self, forKey: .offerLeftoversOnTrash) ?? false
        smartCareParts = try container.decodeIfPresent(Set<SmartCarePart>.self, forKey: .smartCareParts)
            ?? Set(SmartCarePart.allCases)
        lastSmartCare = try container.decodeIfPresent(Date.self, forKey: .lastSmartCare)
        notifications = try container.decodeIfPresent(NotificationSettings.self, forKey: .notifications) ?? NotificationSettings()
        menuBar = try container.decodeIfPresent(MenuBarSettings.self, forKey: .menuBar) ?? MenuBarSettings()
        showDockIcon = try container.decodeIfPresent(Bool.self, forKey: .showDockIcon) ?? true
        finderIntegration = try container.decodeIfPresent(Bool.self, forKey: .finderIntegration) ?? true
        autoCheckUpdates = try container.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? false
        lastUpdateCheck = try container.decodeIfPresent(Date.self, forKey: .lastUpdateCheck)
        keepSidebarExpanded = try container.decodeIfPresent(Bool.self, forKey: .keepSidebarExpanded) ?? false
        cleanup = try container.decodeIfPresent(CleanupSettings.self, forKey: .cleanup) ?? CleanupSettings()
    }
}

/// M22: how long developer items must sit unused before Cleanup ticks them, and where it looks for projects
/// (Settings › Scanning). The defaults are what Cleanup did before these could be changed. Cleanup, Smart Care and the
/// menu-bar clean all read them through `CleanupOptions`.
public struct CleanupSettings: Codable, Equatable, Sendable {
    /// Xcode Build Data: days unbuilt before it's ticked.
    public var buildDataDays = 30
    /// Device Support Files: days unused before they're ticked.
    public var deviceSupportDays = 90
    /// Old Project Dependencies: days without changes before they're ticked, and whether they're ticked at all.
    public var dependencyDays = 60
    public var tickDependencies = true
    /// Folders searched for projects, 3 levels down. Empty: the home folder.
    public var projectFolders: [String] = []
    /// What Settings offers; a hand-edited file is held to it too.
    static let dayRange = 1...365

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = CleanupSettings()
        buildDataDays = try c.decodeIfPresent(Int.self, forKey: .buildDataDays) ?? defaults.buildDataDays
        deviceSupportDays = try c.decodeIfPresent(Int.self, forKey: .deviceSupportDays) ?? defaults.deviceSupportDays
        dependencyDays = try c.decodeIfPresent(Int.self, forKey: .dependencyDays) ?? defaults.dependencyDays
        tickDependencies = try c.decodeIfPresent(Bool.self, forKey: .tickDependencies) ?? defaults.tickDependencies
        projectFolders = try c.decodeIfPresent([String].self, forKey: .projectFolders) ?? defaults.projectFolders
    }

    var buildDataStale: TimeInterval { Self.seconds(buildDataDays) }
    var deviceSupportStale: TimeInterval { Self.seconds(deviceSupportDays) }
    var dependencyStale: TimeInterval { Self.seconds(dependencyDays) }

    static func seconds(_ days: Int) -> TimeInterval {
        TimeInterval(min(max(days, dayRange.lowerBound), dayRange.upperBound)) * 86_400
    }
}

extension AppSettings {
    /// Whether the sidebar shows icons only. `screenWantsRoom`: a review screen asks for the icon-only sidebar
    /// (ignored while the user keeps it expanded). `collapsedByUser`: the user collapsed it with its button.
    public func isSidebarCollapsed(screenWantsRoom: Bool, collapsedByUser: Bool) -> Bool {
        collapsedByUser || (screenWantsRoom && !keepSidebarExpanded)
    }
}

/// Settings persisted as JSON in the app's data folder (re-based under HK_ROOT in development).
public final class SettingsStore: @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL
    private var current: AppSettings
    private var readBlocked = false
    public private(set) var lastError: String?

    public init(fileURL: URL) {
        self.fileURL = fileURL
        let loaded = JSONFile.load(AppSettings.self, from: fileURL)
        current = loaded.value ?? AppSettings()
        lastError = loaded.error
        readBlocked = loaded.unreadableOriginal
    }

    public convenience init(roots: Roots) {
        self.init(fileURL: roots.appData.appendingPathComponent("settings.json"))
    }

    public var settings: AppSettings { lock.withLock { current } }

    public func update(_ change: (inout AppSettings) -> Void) {
        lock.withLock {
            change(&current)
            guard !readBlocked else { return }
            do {
                try JSONFile.save(current, to: fileURL)
                lastError = nil
            } catch {
                lastError = "Couldn't save settings: \(error.localizedDescription)"
                coreLog.error("settings save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// One line of the action history (§2.9).
public struct HistoryEntry: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let date: Date
    public let module: ModuleID
    public let action: String
    public let count: Int
    public let bytes: Int64
    /// The Trash ledger batch this action created, when it moved things (enables Put Back from History).
    public let batch: UUID?
    /// For a put-back action: the batch it restored, so History can tell "put back" from "emptied".
    public let restoredBatch: UUID?

    public init(date: Date = Date(), module: ModuleID, action: String, count: Int, bytes: Int64, batch: UUID? = nil,
                restoredBatch: UUID? = nil) {
        id = UUID()
        self.date = date
        self.module = module
        self.action = action
        self.count = count
        self.bytes = bytes
        self.batch = batch
        self.restoredBatch = restoredBatch
    }
    /// The action as shown on screen. `action` is stored as written ("Moved to Trash"), so History filters and
    /// older entries keep working; on a Mac that says "Bin" this reads "Moved to Bin".
    public var displayAction: String { TrashWording.adapt(action) }
}

/// `history.json`, decoded on first use (M26: not at launch; `preload()` reads it early from a background thread).
public final class HistoryStore: @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL
    /// Nil until the file has been read.
    private var loaded: [HistoryEntry]?
    private var error: String?
    private var readBlocked = false

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public convenience init(roots: Roots) {
        self.init(fileURL: roots.appData.appendingPathComponent("history.json"))
    }

    /// A read or write problem, for the banner. Doesn't read the file itself (the root view asks at first paint).
    public var lastError: String? { lock.withLock { error } }

    /// Reads the file now (any thread).
    public func preload() { lock.withLock { _ = entriesLoadingIfNeeded() } }

    public var all: [HistoryEntry] { lock.withLock { entriesLoadingIfNeeded() } }

    /// Records an action. One that did nothing (count 0: all held back, a second Undo, a stopped uninstall) isn't a line.
    public func append(_ entry: HistoryEntry) {
        guard entry.count > 0 else { return }
        lock.withLock {
            let entries = entriesLoadingIfNeeded() + [entry]
            loaded = entries
            guard !readBlocked else { return }
            do {
                try JSONFile.save(entries, to: fileURL)
                self.error = nil
            } catch {
                self.error = "Couldn't save history: \(error.localizedDescription)"
                coreLog.error("history save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Caller holds the lock. The first call decodes the file.
    private func entriesLoadingIfNeeded() -> [HistoryEntry] {
        if let loaded { return loaded }
        let result = JSONFile.load([HistoryEntry].self, from: fileURL)
        let entries = result.value ?? []
        loaded = entries
        readBlocked = result.unreadableOriginal
        if let problem = result.error { error = problem }
        return entries
    }
}
