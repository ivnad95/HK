import Foundation

/// Texts for free space and its changes: "58.4 GB free", "+1.2 GB", "−300 MB". Decimal units, like Finder.
///
/// Precision is fixed per unit, so a change of 100 MB is visible on a large disk: gigabytes always show one decimal,
/// terabytes two, megabytes are whole (one decimal below 10 MB), kilobytes whole. Rounding is half away from zero,
/// done in integers (no floating-point surprises at .x5), and a figure that would read 1000 moves up a unit.
public enum DiskSpaceFormat {
    /// More than this between the plain free space and Finder's figure is worth explaining (SPEC: "> 1 GB").
    public static let purgeableNoteMinimum: Int64 = 1_000_000_000

    /// "58.4 GB", "494.4 GB", "1.25 TB", "300 MB", "7.3 MB", "512 KB", "512 bytes", "0 KB".
    public static func bytes(_ value: Int64, locale: Locale = .current) -> String {
        let sign = value < 0 ? "\u{2212}" : ""
        return sign + magnitude(value.magnitude, locale: locale)
    }

    /// "+1.2 GB", "−300 MB" (a real minus sign); "0 KB" for no change.
    public static func change(_ delta: Int64, locale: Locale = .current) -> String {
        delta > 0 ? "+" + bytes(delta, locale: locale) : bytes(delta, locale: locale)
    }

    /// "58.4 GB free".
    public static func free(_ available: Int64, locale: Locale = .current) -> String {
        bytes(available, locale: locale) + " free"
    }

    /// "of 494.4 GB".
    public static func total(_ total: Int64, locale: Locale = .current) -> String {
        "of " + bytes(total, locale: locale)
    }

    /// The share of a disk that is in use, as the whole percent to show; nil when the reading cannot be trusted.
    ///
    /// One rule for every place a disk percentage is shown, so the number, the ring and VoiceOver always agree:
    /// - An unknown reading is unknown, never 0%: a disk we could not measure has no percentage.
    /// - The percent is rounded down, so a disk with free space never reads 100%. 100% is for a disk that is really
    ///   full — a disk with gigabytes free used to read "100% used" once the fraction was rounded to the nearest.
    /// - A disk with bytes in use never reads 0%: one byte in a terabyte is 1%, not nothing.
    public static func usedPercent(used: Int64, total: Int64) -> Int? {
        guard total > 0 else { return nil }
        guard used > 0 else { return 0 }
        if used >= total { return 100 } // really full
        return max(1, floorPercent(used: used, total: total))
    }

    /// The used share of a measured disk, as the whole percent to show; nil when the reading cannot be trusted.
    ///
    /// A reading that contradicts itself is unknown rather than 0%: macOS reported no free space at all (and no plain
    /// reading to fall back on), or more free space than the disk has.
    public static func usedPercent(_ disk: DiskStatus?) -> Int? {
        guard let disk, disk.total > 0 else { return nil }
        if disk.available == 0, disk.plainAvailable == nil { return nil }
        if disk.available > disk.total { return nil }
        return usedPercent(used: disk.used, total: disk.total)
    }

    /// The fraction a usage ring should draw: the disk's true used fraction, but never less than the percent the
    /// label shows (a fraction too small to see still shows its 1 %), and nothing at all when the reading is unknown.
    public static func usedRingFraction(_ disk: DiskStatus?) -> Double {
        guard let disk, let percent = usedPercent(disk) else { return 0 }
        return max(disk.usedFraction, Double(percent) / 100)
    }

    /// The used share as it should be read: "72%", or "–" when the reading is unknown.
    public static func usedPercentText(_ disk: DiskStatus?) -> String {
        guard let percent = usedPercent(disk) else { return "–" }
        return "\(percent)%"
    }

    /// "Includes 37.6 GB macOS can free automatically", when Finder's figure is more than 1 GB above the plain free
    /// space (purgeable space: local snapshots, caches macOS manages); nil otherwise.
    public static func purgeableNote(_ disk: DiskStatus?, locale: Locale = .current) -> String? {
        guard let disk, disk.purgeable > purgeableNoteMinimum else { return nil }
        return "Includes \(bytes(disk.purgeable, locale: locale)) macOS can free automatically"
    }

    // MARK: Units

    private static let units = ["KB", "MB", "GB", "TB", "PB", "EB"]

    /// `used` as a whole percent of `total`, rounded down.
    ///
    /// Integers, like the rest of this file: 29 of 100 is 29, not 28 (0.29 * 100 in floating point is
    /// 28.999…, and truncating that would lose a percent).
    private static func floorPercent(used: Int64, total: Int64) -> Int {
        let (scaled, overflow) = used.multipliedReportingOverflow(by: 100)
        if !overflow { return Int(scaled / total) }
        // Only a disk of 92 PB and up overflows; there, floating point is accurate enough for a percent.
        return Int((Double(used) / Double(total) * 100).rounded(.down))
    }

    private static func magnitude(_ value: UInt64, locale: Locale) -> String {
        if value == 0 { return "0 KB" }
        if value < 1000 { return value == 1 ? "1 byte" : "\(value) bytes" }
        var unit = 0
        var scale: UInt64 = 1000
        while true {
            let places = decimals(unit: unit, value: value, scale: scale)
            let shown = rounded(value, scale: scale, places: places)
            // 999.96 GB reads "1000.0 GB": show it as the next unit instead.
            if shown.whole >= 1000, unit < units.count - 1 {
                unit += 1
                scale *= 1000
                continue
            }
            return text(shown, places: places, locale: locale) + " " + units[unit]
        }
    }

    /// GB one decimal; TB and up two; MB whole, but one decimal below 10 MB; KB whole.
    private static func decimals(unit: Int, value: UInt64, scale: UInt64) -> Int {
        switch unit {
        case 0: 0
        case 1: rounded(value, scale: scale, places: 1).whole < 10 ? 1 : 0
        case 2: 1
        default: 2
        }
    }

    private struct Rounded {
        let whole: UInt64
        let fraction: UInt64
    }

    /// `value / scale` to `places` decimals, half away from zero, in integers.
    private static func rounded(_ value: UInt64, scale: UInt64, places: Int) -> Rounded {
        var factor: UInt64 = 1
        for _ in 0..<places { factor *= 10 }
        let step = scale / factor
        let (sum, overflow) = value.addingReportingOverflow(step / 2)
        let steps = overflow ? value / step : sum / step
        return Rounded(whole: steps / factor, fraction: steps % factor)
    }

    private static func text(_ shown: Rounded, places: Int, locale: Locale) -> String {
        guard places > 0 else { return String(shown.whole) }
        let digits = String(shown.fraction)
        let padded = String(repeating: "0", count: max(0, places - digits.count)) + digits
        return String(shown.whole) + (locale.decimalSeparator ?? ".") + padded
    }
}
