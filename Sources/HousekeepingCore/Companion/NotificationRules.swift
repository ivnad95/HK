import Foundation

/// The notifications the companion can send (SPEC §2.8). "App not responding" is not one of them:
/// there's no public way to detect a hung app without per-app Automation prompts.
public enum CompanionAlert: String, Codable, CaseIterable, Sendable {
    case smartCareReminder, trashTooLarge, lowDiskSpace, lowMemory, driveConnected
}

/// One notification to post. `key` is what cooldowns are tracked by (per drive for drives).
public struct CompanionNotice: Sendable, Equatable, Identifiable {
    public let alert: CompanionAlert
    public let key: String
    public let title: String
    public let body: String
    public var id: String { key }
}

/// What the rules engine remembers between readings. Only `lastSent` is persisted, so a relaunch
/// never re-announces drives that were already connected.
public struct CompanionAlertState: Codable, Equatable, Sendable {
    public var lastSent: [String: Date] = [:]
    /// When memory pressure was first seen at "elevated" or worse in the current stretch.
    public var memoryElevatedSince: Date?
    /// Drives seen in the previous reading; nil until the first reading (no announcements at launch).
    public var knownDriveIDs: Set<String>?

    public init() {}

    enum CodingKeys: String, CodingKey { case lastSent }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastSent = try container.decodeIfPresent([String: Date].self, forKey: .lastSent) ?? [:]
    }

    /// Arms the Smart Care reminder when the user turns it on, so the first one comes a full interval later.
    public mutating func armReminder(now: Date) {
        if lastSent[CompanionAlert.smartCareReminder.rawValue] == nil {
            lastSent[CompanionAlert.smartCareReminder.rawValue] = now
        }
    }
}

/// Decides which notifications to send for a status reading. Pure: no clock, no I/O.
public enum NotificationRules {
    /// Minimum time between two notifications with the same key. The Smart Care reminder has its own
    /// interval (`smartCareReminderDays`).
    public static let cooldown: [CompanionAlert: TimeInterval] = [
        .trashTooLarge: 24 * 3600,
        .lowDiskSpace: 12 * 3600,
        .lowMemory: 2 * 3600,
        .driveConnected: 10 * 60,
    ]
    /// Elevated (not critical) memory pressure must last this long before it's worth a notification.
    public static let sustainedPressure: TimeInterval = 2 * 60

    public static func evaluate(status: CompanionStatus, settings: NotificationSettings, lastSmartCare: Date?,
                                now: Date, state: inout CompanionAlertState) -> [CompanionNotice] {
        var notices: [CompanionNotice] = []

        // Book-keeping runs whether or not a switch is on, so turning one on later doesn't fire for the past.
        let driveIDs = Set(status.drives.map(\.id))
        let newDrives = state.knownDriveIDs.map { known in status.drives.filter { !known.contains($0.id) } } ?? []
        state.knownDriveIDs = driveIDs
        if status.memory >= .warning {
            if state.memoryElevatedSince == nil { state.memoryElevatedSince = now }
        } else {
            state.memoryElevatedSince = nil
        }

        if settings.smartCareReminder, let notice = reminder(settings: settings, lastSmartCare: lastSmartCare,
                                                              now: now, state: state) {
            notices.append(notice)
        }
        if settings.trashTooLarge, let trash = status.trash, trash.isMeasured, trash.bytes > settings.trashThresholdBytes {
            notices.append(CompanionNotice(
                alert: .trashTooLarge, key: CompanionAlert.trashTooLarge.rawValue,
                title: "The \(TrashWording.name) holds \(bytes(trash.bytes))",
                body: "That space comes back once the \(TrashWording.name) is emptied. Open it to look through what's there first."))
        }
        if settings.lowDiskSpace, let disk = status.disk, disk.total > 0, disk.available < settings.lowDiskThresholdBytes {
            notices.append(CompanionNotice(
                alert: .lowDiskSpace, key: CompanionAlert.lowDiskSpace.rawValue,
                title: "\(disk.name) is getting full",
                body: "\(bytes(disk.available)) left. Cleanup and Space Lens can show what's taking the space."))
        }
        if settings.lowMemory, let since = state.memoryElevatedSince,
           status.memory == .critical || now.timeIntervalSince(since) >= sustainedPressure {
            notices.append(CompanionNotice(
                alert: .lowMemory, key: CompanionAlert.lowMemory.rawValue,
                title: status.memory == .critical ? "Memory pressure is critical" : "Memory is running low",
                body: "Your Mac is short of memory. Quitting apps you aren't using gives it back."))
        }
        if settings.driveConnected {
            for drive in newDrives {
                let free = drive.total > 0 ? "\(bytes(drive.available)) free of \(bytes(drive.total)). " : ""
                notices.append(CompanionNotice(
                    alert: .driveConnected, key: "\(CompanionAlert.driveConnected.rawValue):\(drive.id)",
                    title: "“\(drive.name)” is connected",
                    body: free + "Eject it from the HouseKeeper menu when you're done."))
            }
        }

        let due = notices.filter { notice in
            guard let last = state.lastSent[notice.key] else { return true }
            let wait = notice.alert == .smartCareReminder ? 0 : cooldown[notice.alert, default: 3600]
            return now.timeIntervalSince(last) >= wait
        }
        for notice in due { state.lastSent[notice.key] = now }
        return due
    }

    /// Weekly (or every `smartCareReminderDays`) reminder, counted from the later of the last Smart Care
    /// run and the last reminder.
    private static func reminder(settings: NotificationSettings, lastSmartCare: Date?, now: Date,
                                 state: CompanionAlertState) -> CompanionNotice? {
        let interval = TimeInterval(max(1, settings.smartCareReminderDays)) * 86_400
        let lastReminder = state.lastSent[CompanionAlert.smartCareReminder.rawValue]
        let reference = [lastSmartCare, lastReminder].compactMap { $0 }.max()
        if let reference, now.timeIntervalSince(reference) < interval { return nil }
        let body: String
        if let lastSmartCare {
            let days = max(1, Int(now.timeIntervalSince(lastSmartCare) / 86_400))
            body = "It's been \(days) day\(days == 1 ? "" : "s") since Smart Care last checked your Mac."
        } else {
            body = "Smart Care hasn't checked your Mac yet. One click looks at everything you've enabled."
        }
        return CompanionNotice(alert: .smartCareReminder, key: CompanionAlert.smartCareReminder.rawValue,
                               title: "Time for Smart Care", body: body)
    }

    static func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
}

/// Persists `CompanionAlertState.lastSent` (cooldowns survive relaunches). The file is read on first use or
/// `preload()`, not when the store is created at launch (M26).
public final class CompanionAlertStore: @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL
    /// Nil until the file has been read.
    private var loaded: CompanionAlertState?
    private var error: String?
    private var readBlocked = false

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// A read or write problem. Doesn't read the file itself.
    public var lastError: String? { lock.withLock { error } }

    /// Reads the file now (any thread).
    public func preload() { lock.withLock { _ = stateLoadingIfNeeded() } }

    public convenience init(roots: Roots) {
        self.init(fileURL: roots.appData.appendingPathComponent("notifications.json"))
    }

    public var state: CompanionAlertState { lock.withLock { stateLoadingIfNeeded() } }

    /// Applies `change`; saves only when the persisted part (`lastSent`) changed.
    @discardableResult
    public func update<T>(_ change: (inout CompanionAlertState) -> T) -> T {
        lock.withLock {
            var current = stateLoadingIfNeeded()
            let before = current.lastSent
            let result = change(&current)
            loaded = current
            guard current.lastSent != before, !readBlocked else { return result }
            do {
                try JSONFile.save(current, to: fileURL)
                error = nil
            } catch {
                self.error = "Couldn't save notification times: \(error.localizedDescription)"
                coreLog.error("notification state save failed: \(error.localizedDescription, privacy: .public)")
            }
            return result
        }
    }

    /// Caller holds the lock. The first call decodes the file.
    private func stateLoadingIfNeeded() -> CompanionAlertState {
        if let loaded { return loaded }
        let result = JSONFile.load(CompanionAlertState.self, from: fileURL)
        let state = result.value ?? CompanionAlertState()
        loaded = state
        readBlocked = result.unreadableOriginal
        if let problem = result.error { error = problem }
        return state
    }
}
