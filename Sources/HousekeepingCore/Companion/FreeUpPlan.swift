import Foundation

/// "Free up now" (M23): the menu-bar quick clean, Free Up RAM and Quit Idle Apps as one reviewed list. Built from
/// figures it is handed, so it never reads anything itself; the parts run in this order, each through its own
/// existing path (TrashService with Undo, macOS's purge, a polite quit), and only after the user confirms the list.
public struct FreeUpPlan: Sendable, Equatable {
    /// What the quick clean found (`QuickCleanPlan`), or nil when there was no scan yet.
    public struct Junk: Sendable, Equatable {
        public let bytes: Int64
        public let count: Int
        /// Category titles, largest first.
        public let categories: [String]
        public let needsAccess: Bool

        public init(bytes: Int64, count: Int, categories: [String], needsAccess: Bool) {
            self.bytes = bytes
            self.count = count
            self.categories = categories
            self.needsAccess = needsAccess
        }
    }

    public struct Part: Sendable, Equatable, Identifiable {
        public enum Kind: String, Sendable, CaseIterable { case junk, memory, idleApps }

        public let kind: Kind
        public let title: String
        public let detail: String
        /// What it should give back, when that can be said in bytes (idle apps: none; their memory is a guess).
        public let bytes: Int64?
        /// False when there is nothing to do, or the figures couldn't be read; `detail` says which.
        public let isAvailable: Bool
        public var id: Kind { kind }
    }

    /// Always `junk`, `memory`, `idleApps`: the order they run in.
    public let parts: [Part]
    /// Ticked parts. Starts as every available part; unavailable kinds are ignored even if present.
    public var selected: Set<Part.Kind>
    private let idleCount: Int

    public init(junk: Junk?, scanning: Bool = false, cachedMemory: UInt64?, idleApps: [IdleApp]) {
        parts = [Self.junkPart(junk, scanning: scanning), Self.memoryPart(cachedMemory), Self.idlePart(idleApps)]
        selected = Set(parts.filter(\.isAvailable).map(\.kind))
        idleCount = idleApps.count
    }

    public var availableParts: [Part] { parts.filter(\.isAvailable) }
    public var selectedParts: [Part] { parts.filter { $0.isAvailable && selected.contains($0.kind) } }

    public mutating func toggle(_ kind: Part.Kind) {
        guard parts.contains(where: { $0.kind == kind && $0.isAvailable }) else { return }
        if selected.contains(kind) { selected.remove(kind) } else { selected.insert(kind) }
    }

    /// "About 16 GB back · 3 apps quit"; what the row under the button promises, no more.
    public var summary: String {
        guard !availableParts.isEmpty else { return "Nothing to free right now" }
        let picked = selectedParts
        guard !picked.isEmpty else { return "Nothing ticked" }
        var pieces: [String] = []
        let bytes = picked.compactMap(\.bytes).reduce(0, +)
        if bytes > 0 { pieces.append("About \(Self.file(bytes)) back") }
        if picked.contains(where: { $0.kind == .idleApps }) { pieces.append("\(Self.apps(idleCount)) quit") }
        return pieces.joined(separator: " · ")
    }

    // MARK: Parts

    private static func junkPart(_ junk: Junk?, scanning: Bool) -> Part {
        let title = "Safe junk"
        guard let junk else { return Part(kind: .junk, title: title, detail: scanning ? "Looking…" : "Not checked yet", bytes: nil, isAvailable: false) }
        guard junk.count > 0 else {
            return Part(kind: .junk, title: title,
                        detail: junk.needsAccess ? "Some places need Full Disk Access to check" : "No safe junk found",
                        bytes: nil, isAvailable: false)
        }
        let kinds = junk.categories.map { $0.lowercased() }
        let what = kinds.isEmpty ? "" : " of " + ListFormatter.localizedString(byJoining: kinds)
        let note = junk.needsAccess ? " · more may need Full Disk Access" : ""
        return Part(kind: .junk, title: title, detail: file(junk.bytes) + what + note, bytes: junk.bytes, isAvailable: true)
    }

    private static func memoryPart(_ cached: UInt64?) -> Part {
        let title = "File cache"
        guard let cached else { return Part(kind: .memory, title: title, detail: "Not read yet", bytes: nil, isAvailable: false) }
        guard cached >= MemoryRelief.noticeable else {
            return Part(kind: .memory, title: title, detail: "Little cached", bytes: nil, isAvailable: false)
        }
        let text = ByteCountFormatter.string(fromByteCount: Int64(clamping: cached), countStyle: .memory)
        return Part(kind: .memory, title: title, detail: "\(text) cached", bytes: Int64(clamping: cached), isAvailable: true)
    }

    private static func idlePart(_ idle: [IdleApp]) -> Part {
        let title = "Idle apps"
        guard let shortest = idle.map(\.unused).min() else {
            return Part(kind: .idleApps, title: title, detail: "None idle", bytes: nil, isAvailable: false)
        }
        return Part(kind: .idleApps, title: title, detail: "\(apps(idle.count)) unused for \(IdleApps.duration(shortest)) or more",
                    bytes: nil, isAvailable: true)
    }

    private static func file(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
    private static func apps(_ count: Int) -> String { count == 1 ? "1 app" : "\(count) apps" }
}
