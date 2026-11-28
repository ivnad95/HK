import Foundation

/// When each app was last brought to the front, as seen while Housekeeper runs (M17). Kept in memory only: never
/// saved, never sent. Apps that were already open when watching began count from that moment, so nothing looks
/// idle until Housekeeper has watched for at least the threshold.
public struct AppActivity: Sendable, Equatable {
    public let watchingSince: Date
    private var lastActive: [Int32: Date] = [:]

    public init(watchingSince: Date = Date()) { self.watchingSince = watchingSince }

    public mutating func activated(_ pid: Int32, at date: Date = Date()) { lastActive[pid] = date }
    public mutating func forget(_ pid: Int32) { lastActive[pid] = nil }

    /// How long the app has gone without being brought to the front, as far as Housekeeper can tell.
    public func unused(_ pid: Int32, launched: Date?, now: Date = Date()) -> TimeInterval {
        let since = lastActive[pid] ?? max(watchingSince, launched ?? watchingSince)
        return max(0, now.timeIntervalSince(since))
    }

    /// True when Housekeeper saw the app in front at some point (otherwise the time counts from watching or launch).
    public func wasSeen(_ pid: Int32) -> Bool { lastActive[pid] != nil }
}

/// An app offered by "Quit Idle Apps", with how long it has gone unused.
public struct IdleApp: Sendable, Equatable, Identifiable {
    public let app: MemoryApp
    public let unused: TimeInterval
    public var id: Int32 { app.pid }

    public init(app: MemoryApp, unused: TimeInterval) {
        self.app = app
        self.unused = unused
    }
}

/// "Quit Idle Apps" (M17, a user-directed scope change): regular apps nobody has switched to for a while. They
/// still hold memory; quitting them (politely, on a click, after review) gives it back. Read-only here.
/// Not "apps without windows": macOS's window list can't tell a closed app's leftover windows from minimised or
/// other-Space document windows (measured 2026-10-20), and guessing wrong would call a working app idle.
public enum IdleApps {
    /// Unused for at least this long.
    public static let threshold: TimeInterval = 30 * 60

    /// Apps that can keep playing, or stay in a call, while you work elsewhere. Listed, but not ticked by default.
    public static let audioBundleIDs: Set<String> = [
        "com.apple.Music", "com.apple.podcasts", "com.apple.TV", "com.apple.iBooksX", "com.spotify.client",
        "us.zoom.xos", "com.microsoft.teams2", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.apple.FaceTime",
    ]

    public static func mayPlayAudio(_ app: MemoryApp) -> Bool {
        app.bundleID.map(audioBundleIDs.contains) ?? false
    }

    /// Regular apps unused for `threshold` or longer, largest first. Never Housekeeper, Finder or the frontmost app.
    public static func find(_ apps: [RunningAppInfo], activity: AppActivity, footprints: [Int32: UInt64],
                            frontmost: Int32?, ownBundleID: String?, ownPID: Int32, now: Date = Date(),
                            threshold: TimeInterval = threshold) -> [IdleApp] {
        var excluded = MemoryApps.excludedBundleIDs
        if let ownBundleID { excluded.insert(ownBundleID) }
        let idle = apps.compactMap { app -> IdleApp? in
            guard app.kind == .regular, !app.isTerminated, app.pid > 0, app.pid != ownPID, app.pid != frontmost else { return nil }
            if let id = app.bundleID, excluded.contains(id) { return nil }
            let unused = activity.unused(app.pid, launched: app.launchDate, now: now)
            guard unused >= threshold else { return nil }
            let memory = MemoryApp(pid: app.pid, bundleID: app.bundleID, name: app.name, footprint: footprints[app.pid] ?? 0)
            return IdleApp(app: memory, unused: unused)
        }
        return idle.sorted {
            $0.app.footprint != $1.app.footprint ? $0.app.footprint > $1.app.footprint : $0.app.name < $1.app.name
        }
    }

    /// The apps ticked when the list opens: everything except apps that may be playing audio.
    public static func defaultSelection(_ apps: [IdleApp]) -> Set<Int32> {
        Set(apps.filter { !mayPlayAudio($0.app) }.map(\.app.pid))
    }

    /// "2 h", "45 min": how long an app has gone unused.
    public static func duration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = seconds >= 3600 ? [.day, .hour] : [.minute]
        formatter.maximumUnitCount = 1
        return formatter.string(from: max(60, seconds)) ?? ""
    }
}

/// What "Free Up RAM" did, measured: memory figures read before and after the purge. Nothing here is estimated.
public struct MemoryRelief: Sendable, Equatable {
    public let cachedBefore: UInt64
    public let cachedAfter: UInt64
    public let freeBefore: UInt64
    public let freeAfter: UInt64

    public init(before: MemoryFigures, after: MemoryFigures) {
        cachedBefore = before.cached
        cachedAfter = after.cached
        freeBefore = before.free
        freeAfter = after.free
    }

    /// How much cache was dropped (zero if macOS refilled it faster than it was dropped).
    public var cacheDropped: UInt64 { cachedBefore > cachedAfter ? cachedBefore - cachedAfter : 0 }
    public var freeGained: UInt64 { freeAfter > freeBefore ? freeAfter - freeBefore : 0 }

    /// Below this, the result says there was little to drop rather than claiming a number.
    public static let noticeable: UInt64 = 64 << 20

    public var summary: String {
        guard cacheDropped >= Self.noticeable else {
            return "macOS had little cached, so there was not much to drop. \(Self.format(freeAfter)) free."
        }
        return "Dropped \(Self.format(cacheDropped)) of cached files. \(Self.format(freeAfter)) free now."
    }

    static func format(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }
}
