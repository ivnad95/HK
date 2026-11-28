import Darwin
import Foundation

/// M23: disk traffic per running app, helper processes included (same user only), from the same read-only process
/// walk as the memory and CPU lists (`MemoryApps.perApp`).
public enum AppDiskIO {
    /// Cumulative bytes read plus written per root app, including descendant processes.
    public static func bytes(of roots: Set<Int32>) -> [Int32: UInt64] { MemoryApps.perApp(roots, measure: bytes) }

    /// Bytes per second per app between two readings `seconds` apart. Apps missing from either reading, or whose
    /// count went backwards (a reused pid), are left out; zero or negative `seconds` gives nothing.
    public static func rates(from old: [Int32: UInt64], to new: [Int32: UInt64], seconds: Double) -> [Int32: Double] {
        AppRates.perSecond(from: old, to: new, seconds: seconds)
    }

    static func bytes(_ usage: rusage_info_v4) -> UInt64 { usage.ri_diskio_bytesread &+ usage.ri_diskio_byteswritten }
}

/// M23: energy billed to each running app (helpers included), as macOS accounts it for Activity Monitor's Energy tab.
public enum AppEnergy {
    /// Cumulative nanojoules per root app, including descendant processes.
    public static func billed(of roots: Set<Int32>) -> [Int32: UInt64] { MemoryApps.perApp(roots, measure: nanojoules) }

    /// Average watts per app between two readings `seconds` apart; the same drop rules as `AppDiskIO.rates`.
    public static func watts(from old: [Int32: UInt64], to new: [Int32: UInt64], seconds: Double) -> [Int32: Double] {
        AppRates.perSecond(from: old, to: new, seconds: seconds).mapValues { $0 / 1_000_000_000 }
    }

    static func nanojoules(_ usage: rusage_info_v4) -> UInt64 { usage.ri_billed_energy }
}

enum AppRates {
    /// Units per second from two cumulative readings (the monotonic guard `AppCPU.percents` uses).
    static func perSecond(from old: [Int32: UInt64], to new: [Int32: UInt64], seconds: Double) -> [Int32: Double] {
        guard seconds > 0 else { return [:] }
        var result: [Int32: Double] = [:]
        for (pid, now) in new {
            guard let before = old[pid], now >= before else { continue }
            result[pid] = Double(now - before) / seconds
        }
        return result
    }
}
