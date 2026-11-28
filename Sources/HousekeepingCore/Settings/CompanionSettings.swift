import Foundation

/// What Smart Care runs (Settings › Scanning). Each part maps to one module scan.
public enum SmartCarePart: String, Codable, CaseIterable, Sendable, Identifiable {
    case cleanup, duplicates, leftovers, privacy, startup
    public var id: String { rawValue }
}

/// Notification switches and thresholds (Settings › Notifications, SPEC §2.8).
/// Notifications are only sent while Housekeeper is running; permission is asked when the user
/// first turns one on, never at launch.
public struct NotificationSettings: Codable, Equatable, Sendable {
    public var smartCareReminder = false
    public var smartCareReminderDays = 7
    public var trashTooLarge = false
    public var trashThresholdBytes: Int64 = 2_000_000_000
    public var lowDiskSpace = false
    public var lowDiskThresholdBytes: Int64 = 50_000_000_000
    public var lowMemory = false
    public var driveConnected = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        smartCareReminder = try c.decodeIfPresent(Bool.self, forKey: .smartCareReminder) ?? false
        smartCareReminderDays = try c.decodeIfPresent(Int.self, forKey: .smartCareReminderDays) ?? 7
        trashTooLarge = try c.decodeIfPresent(Bool.self, forKey: .trashTooLarge) ?? false
        trashThresholdBytes = try c.decodeIfPresent(Int64.self, forKey: .trashThresholdBytes) ?? 2_000_000_000
        lowDiskSpace = try c.decodeIfPresent(Bool.self, forKey: .lowDiskSpace) ?? false
        lowDiskThresholdBytes = try c.decodeIfPresent(Int64.self, forKey: .lowDiskThresholdBytes) ?? 50_000_000_000
        lowMemory = try c.decodeIfPresent(Bool.self, forKey: .lowMemory) ?? false
        driveConnected = try c.decodeIfPresent(Bool.self, forKey: .driveConnected) ?? false
    }
}

/// Menu-bar companion (Settings › Menu, SPEC §2.8, plus the M11 live dashboard).
public struct MenuBarSettings: Codable, Equatable, Sendable {
    public var showMenuBarExtra = true
    public var showFreeSpace = true
    public var showMemory = true
    /// Download and upload speed (M11). Settings files from before it existed read as on.
    public var showNetwork = true
    public var showTrash = true
    public var showDrives = true
    /// Free Up RAM, Quit Idle Apps and Flush DNS (M17). Settings files from before it existed read as on.
    public var showQuickActions = true
    /// M20 Live tab tiles. Settings files from before them read as on.
    public var showCPU = true
    public var showGPU = true
    public var showTemperatures = true
    public var showBattery = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showMenuBarExtra = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarExtra) ?? true
        showFreeSpace = try c.decodeIfPresent(Bool.self, forKey: .showFreeSpace) ?? true
        showMemory = try c.decodeIfPresent(Bool.self, forKey: .showMemory) ?? true
        showNetwork = try c.decodeIfPresent(Bool.self, forKey: .showNetwork) ?? true
        showTrash = try c.decodeIfPresent(Bool.self, forKey: .showTrash) ?? true
        showDrives = try c.decodeIfPresent(Bool.self, forKey: .showDrives) ?? true
        showQuickActions = try c.decodeIfPresent(Bool.self, forKey: .showQuickActions) ?? true
        showCPU = try c.decodeIfPresent(Bool.self, forKey: .showCPU) ?? true
        showGPU = try c.decodeIfPresent(Bool.self, forKey: .showGPU) ?? true
        showTemperatures = try c.decodeIfPresent(Bool.self, forKey: .showTemperatures) ?? true
        showBattery = try c.decodeIfPresent(Bool.self, forKey: .showBattery) ?? true
    }
}
