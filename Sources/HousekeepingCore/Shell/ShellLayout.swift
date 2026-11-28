import Foundation

/// The sidebar's sections (design v2): what each groups, in order. Every module appears exactly once.
public enum ModuleSection: String, CaseIterable, Sendable, Identifiable {
    case overview, clean, optimize, protect

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .clean: "Clean"
        case .optimize: "Optimize"
        case .protect: "Protect"
        }
    }

    public var modules: [ModuleID] {
        switch self {
        case .overview: [.smartCare]
        case .clean: [.cleanup, .myClutter, .spaceLens]
        case .optimize: [.performance, .applications]
        case .protect: [.protection]
        }
    }

    /// The section a module is listed in.
    public static func of(_ module: ModuleID) -> ModuleSection {
        allCases.first { $0.modules.contains(module) } ?? .overview
    }
}

/// Short texts for small badges (sidebar rows, the disk indicator).
public enum BadgeText {
    /// "2.13 GB", "450.5 MB", "7.3 MB", "98 KB", "512 bytes"; nil when there's nothing to show (zero or negative).
    /// Rounds exactly like `ByteCountFormatter`'s file style, which the page headers use ("896.2 MB found"), so a
    /// badge never disagrees with the title beside it (M26 D10, M22 P3-4): kilobytes whole, megabytes to one
    /// decimal, gigabytes and up to two, trailing zeros dropped; decimal units like Finder.
    public static func bytes(_ value: Int64, locale: Locale = .current) -> String? {
        guard value > 0 else { return nil }
        let units = ["KB", "MB", "GB", "TB", "PB"]
        guard value >= 1000 else { return value == 1 ? "1 byte" : "\(value) bytes" }
        var amount = Double(value) / 1000
        var unit = 0
        // Moves up a unit once the rounded figure would read 1000 (e.g. 999.7 KB → 1 MB).
        while unit < units.count - 1 && rounded(amount, decimals: decimals[unit]) >= 1000 {
            amount /= 1000
            unit += 1
        }
        let shown = rounded(amount, decimals: decimals[unit]) // half away from zero here, not by the formatter (half-even)
        let text = shown.formatted(.number.precision(.fractionLength(0...decimals[unit])).locale(locale).grouping(.never))
        return "\(text) \(units[unit])"
    }

    /// Decimals per unit, as `ByteCountFormatter` (file style) shows them: KB 0, MB 1, GB/TB/PB 2.
    private static let decimals = [0, 1, 2, 2, 2]

    /// "3", "999+"; nil for zero.
    public static func count(_ value: Int) -> String? {
        guard value > 0 else { return nil }
        return value > 999 ? "999+" : "\(value)"
    }

    /// The value as it will be shown, rounded half away from zero to `decimals` places.
    private static func rounded(_ amount: Double, decimals: Int) -> Double {
        let scale = pow(10.0, Double(decimals))
        return (amount * scale).rounded() / scale
    }
}
