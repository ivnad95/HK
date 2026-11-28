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

    /// "Includes 37.6 GB macOS can free automatically", when Finder's figure is more than 1 GB above the plain free
    /// space (purgeable space: local snapshots, caches macOS manages); nil otherwise.
    public static func purgeableNote(_ disk: DiskStatus?, locale: Locale = .current) -> String? {
        guard let disk, disk.purgeable > purgeableNoteMinimum else { return nil }
        return "Includes \(bytes(disk.purgeable, locale: locale)) macOS can free automatically"
    }

    // MARK: Units

    private static let units = ["KB", "MB", "GB", "TB", "PB", "EB"]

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
