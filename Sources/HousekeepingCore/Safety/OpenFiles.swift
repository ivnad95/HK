import Foundation

/// M24b: the files and folders this user's processes have open right now, so a cache a tool is writing into is never
/// moved out from under it. `OpenOwners` (M18) needs a bundle ID, and CLI tools have none: `uv`, `npm`, a Gradle
/// daemon, `ollama`, `node` and `docker` all write into caches Cleanup lists. Read right before moving only
/// (`OpenFiles.snapshot`), never for a scan: tens of thousands of open files change by the second and would churn
/// what's ticked.
///
/// This is a second pass beside `WorkInProgress`, not one more line in it. That one answers "is this a project being
/// worked on" from working directories and editor history, which is true even when no file in the project is open;
/// this one answers "does a process have it open right now", which is true even when the cache sits in no project at
/// all (`~/Library/Caches/uv` under a running `uv sync`). The two `lsof` reads also differ in size: one line per
/// process there, tens of thousands of lines here.
///
/// The idea of asking `lsof` once and leaving every candidate with an open path beneath it alone comes from cleanzo
/// (`usage_darwin.go`, `junk.go`; MIT) and mac-cleanup-go (`process_lock.go`; MIT). The code here is Housekeeper's own.
public struct OpenFileSet: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Hashable {
        /// Normalised, as `lsof` prints it: the kernel's real path, so only the item side needs resolving.
        public let path: String
        /// The full command name (`+c 0`): "uv", "node", "Google Chrome Helper".
        public let command: String

        public init(path: String, command: String) {
            self.path = path
            self.command = command
        }
    }

    /// One entry per path in case-insensitive path order; the first process seen names the command.
    public let entries: [Entry]
    /// False when `lsof` didn't answer in time or failed (M24b review): then nothing is known, which is not the
    /// same as nothing open, and `OpenFiles.heldBack` keeps the owner-sensitive items in place.
    public let checked: Bool
    /// `entries`' paths lower-cased, in the same order, for the bisection in `command(holding:)`.
    private let keys: [String]

    public init(entries: [Entry] = [], checked: Bool = true) {
        self.checked = checked
        var seen: Set<String> = []
        let keyed = entries.map { ($0, $0.path.lowercased()) }
            .filter { seen.insert($0.1).inserted }
            .sorted { $0.1 < $1.1 }
        self.entries = keyed.map(\.0)
        keys = keyed.map(\.1)
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// The command holding `path`, or something inside it, open; nil when nothing is. `path` may be logical: it's
    /// resolved and compared case-insensitively, as `WorkSignals.activity` does. Everything inside `path` sorts in one
    /// block that starts at `path + "/"` (a sibling such as `uv-old` sorts before it, since "-" < "/"), so one
    /// bisection finds the first open path inside, in path order.
    public func command(holding path: String) -> String? {
        let subject = PathUtils.resolvePartially(PathUtils.normalize(path)).lowercased()
        let exact = firstIndex(atLeast: subject)
        if exact < keys.count, keys[exact] == subject { return entries[exact].command }
        let inside = firstIndex(atLeast: subject + "/")
        guard inside < keys.count, keys[inside].hasPrefix(subject + "/") else { return nil }
        return entries[inside].command
    }

    private func firstIndex(atLeast key: String) -> Int {
        var low = 0
        var high = keys.count
        while low < high {
            let mid = (low + high) / 2
            if keys[mid] < key { low = mid + 1 } else { high = mid }
        }
        return low
    }
}

public enum OpenFiles {
    public static let lsofTimeout = WorkInProgress.lsofTimeout
    static let keptTypes: Set<Substring> = ["REG", "DIR"]

    /// This user's files (`-u`) ANDed (`-a`; without it `lsof` ORs the selections) with every descriptor but the
    /// working directory (`WorkInProgress`'s own signal), program text, memory maps and the root directory. No DNS
    /// or port lookups, no warnings, full command names; "p<pid>", "c<command>", "f<fd>", "t<type>", "n<path>" lines.
    public static func lsofArguments(uid: uid_t = getuid()) -> [String] {
        ["-a", "-d", "^cwd,^txt,^mem,^rtd", "-u", String(uid), "-n", "-P", "-w", "+c", "0", "-F", "pctn"]
    }

    /// Read now; after `timeout` or on any failure the set is empty and `checked` is false, so the move still goes
    /// ahead but the items an open tool could be writing into stay in place with a reason. On a busy Mac: 52,000
    /// lines, 10,000 of them paths, in a quarter of a second.
    public static func snapshot(runner: any CommandRunning, timeout: Duration = lsofTimeout) async -> OpenFileSet {
        let output: String? = await withTimeout(timeout) {
            let result = try? await runner.run(WorkInProgress.lsof, lsofArguments())
            return result?.succeeded == true ? result?.stdout : nil
        }
        guard let output else { return OpenFileSet(entries: [], checked: false) }
        return OpenFileSet(entries: entries(fromLsof: output))
    }

    /// Regular files and folders with a path; sockets, pipes, devices and kqueues have none worth matching.
    public static func entries(fromLsof output: String) -> [OpenFileSet.Entry] {
        var command = ""
        var type: Substring = ""
        var entries: [OpenFileSet.Entry] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tag = line.first else { continue }
            let value = line.dropFirst()
            switch tag {
            case "c": command = String(value)
            case "t": type = value
            case "n":
                defer { type = "" }
                guard keptTypes.contains(type), value.hasPrefix("/") else { continue }
                entries.append(.init(path: PathUtils.normalize(unescaped(value)), command: command))
            default: break
            }
        }
        return entries
    }

    /// Outside a UTF-8 locale (a Finder-launched app has none) `lsof` prints each non-ASCII byte as `\xNN`; the bytes
    /// go back and decode lossily.
    // ponytail: a name that really contains `\x` plus two hex digits is read as an escape; run lsof through `env
    // LC_ALL=C.UTF-8` if that ever matters.
    static func unescaped(_ name: Substring) -> String {
        guard name.contains("\\x") else { return String(name) }
        var bytes: [UInt8] = []
        var rest = name
        while let escape = rest.range(of: "\\x") {
            bytes += rest[..<escape.lowerBound].utf8
            let hex = rest[escape.upperBound...].prefix(2)
            if hex.count == 2, hex.allSatisfy(\.isHexDigit), let byte = UInt8(hex, radix: 16) {
                bytes.append(byte)
                rest = rest[hex.endIndex...]
            } else {
                bytes += "\\x".utf8
                rest = rest[escape.upperBound...]
            }
        }
        bytes += rest.utf8
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: Hold-back

    /// Items with an open file or folder at or inside them, with the reason for the summary (the shape of
    /// `OpenOwners.heldBack`). Not items inside an open folder: a watcher on `~/Library/Caches` says nothing about one
    /// cache in it.
    public static func heldBack(_ items: [ScanItem], open: OpenFileSet) -> [(item: ScanItem, reason: String)] {
        guard open.checked else { return items.filter(\.quitOwnerFirst).map { ($0, uncheckedReason) } }
        guard !open.isEmpty else { return [] }
        return items.compactMap { item in open.command(holding: item.url.path).map { (item, heldBackReason($0)) } }
    }

    public static func heldBackReason(_ command: String) -> String {
        "\(command) has it open, so this was left in place. Quit it and try again."
    }

    /// When `lsof` didn't answer: only the items whose category waits for an open owner (caches, logs) stay put.
    public static let uncheckedReason =
        "Housekeeper couldn't check what's open right now, so this was left in place. Try again in a moment."
}

/// Act time, in one order for Cleanup, Smart Care and the menu-bar clean: an open owner app first (M18), then a
/// project being worked on (M24), then anything a process has open (M24b). An item held by one pass isn't offered to
/// the next, so each is reported once, with the reason the user can act on most directly.
public enum InUse {
    public static func heldBack(_ items: [ScanItem], openApps: Set<String>, work: WorkSignals,
                                open: OpenFileSet) -> [(item: ScanItem, reason: String)] {
        let owners = OpenOwners.heldBack(items, openApps: openApps)
        let working = WorkInProgress.heldBack(remaining(items, after: owners), signals: work)
        let holding = OpenFiles.heldBack(remaining(items, after: owners + working), open: open)
        return owners + working + holding
    }

    private static func remaining(_ items: [ScanItem], after held: [(item: ScanItem, reason: String)]) -> [ScanItem] {
        let ids = Set(held.map(\.item.id))
        return items.filter { !ids.contains($0.id) }
    }
}
