import Foundation

/// What the Trash holds, explained: moving things to the Trash frees nothing on the disk until the Trash is emptied.
/// Measuring is `TrashStatus.measure` (FileWalker, allocated sizes, read-only); a Trash macOS won't let us read
/// reports "needs Full Disk Access" instead of failing.
public enum TrashUsage {
    /// The Trash of the startup disk's user (`~/.Trash`, re-based under HK_ROOT).
    public static func folder(_ roots: Roots) -> URL { roots.home(".Trash") }

    public static func measure(_ roots: Roots) -> TrashStatus { TrashStatus.measure(folder(roots)) }

    /// "12.3 GB in the Trash, empty it to free the space"; "Measuring the Trash needs Full Disk Access";
    /// nil while unknown, when the Trash is empty, or when it can't be read for another reason (logged by `measure`).
    public static func note(_ trash: TrashStatus?, locale: Locale = .current) -> String? {
        guard let trash else { return nil }
        switch trash.state {
        case .measured:
            guard trash.items > 0, trash.bytes > 0 else { return nil }
            return "\(DiskSpaceFormat.bytes(trash.bytes, locale: locale)) in the \(TrashWording.name), empty it to free the space"
        case .needsFullDiskAccess:
            return needsAccessNote
        case .unavailable:
            return nil
        }
    }

    public static let needsAccessNote = "Measuring the \(TrashWording.name) needs Full Disk Access"

    /// For a clean summary, where the Trash was just filled: always says something once measured.
    /// "12.3 GB in the Trash, empty it to free the space", "The Trash is empty", the access note, or the reason.
    public static func summaryLine(_ trash: TrashStatus, locale: Locale = .current) -> String {
        if case .unavailable(let reason) = trash.state { return "The \(TrashWording.name) can't be measured: \(reason)" }
        return note(trash, locale: locale) ?? "The \(TrashWording.name) is empty"
    }
}
