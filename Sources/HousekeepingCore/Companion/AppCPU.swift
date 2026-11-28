import Darwin
import Foundation

/// M20: CPU used by each running app, its helper processes included (same user only). Read-only, like
/// `MemoryApps.footprints`; percentages follow Activity Monitor (100 % = one full core).
public enum AppCPU {
    /// User + system CPU time in nanoseconds per root app, including descendant processes.
    public static func times(of roots: Set<Int32>) -> [Int32: UInt64] {
        MemoryApps.perApp(roots, measure: nanoseconds)
    }

    /// Percent of one core per app between two readings `seconds` apart. Apps missing from either reading are left out.
    public static func percents(from old: [Int32: UInt64], to new: [Int32: UInt64], seconds: Double) -> [Int32: Double] {
        guard seconds > 0 else { return [:] }
        var result: [Int32: Double] = [:]
        for (pid, now) in new {
            guard let before = old[pid], now >= before else { continue }
            result[pid] = Double(now - before) / (seconds * 1_000_000_000) * 100
        }
        return result
    }

    /// These are Mach ticks on Apple silicon; the timebase turns them into nanoseconds.
    static func nanoseconds(_ usage: rusage_info_v4) -> UInt64 {
        (usage.ri_user_time &+ usage.ri_system_time) * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
    }

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()
}
