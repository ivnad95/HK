import Darwin
import Foundation

/// Small, allocation-light helpers for path strings. All comparisons are component-wise.
public enum PathUtils {
    /// `realpath(3)`; nil if the path (or a component) doesn't exist or can't be resolved.
    public static func realPath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Resolves the longest existing ancestor and appends the remainder unchanged.
    /// Used for paths that may not exist yet (deny rules, fixture roots).
    public static func resolvePartially(_ path: String) -> String {
        var head = normalize(path)
        var tail: [String] = []
        while head != "/" {
            if let real = realPath(head) {
                return tail.isEmpty ? real : join(real, tail.reversed().joined(separator: "/"))
            }
            tail.append((head as NSString).lastPathComponent)
            head = (head as NSString).deletingLastPathComponent
            if head.isEmpty { head = "/" }
        }
        return "/" + tail.reversed().joined(separator: "/")
    }

    /// The real location of an item *without* following a final symlink:
    /// `realpath(parent) + "/" + name`.
    public static func location(_ path: String) -> String? {
        let normalized = normalize(path)
        guard normalized != "/" else { return "/" }
        let parent = (normalized as NSString).deletingLastPathComponent
        let name = (normalized as NSString).lastPathComponent
        guard let realParent = realPath(parent.isEmpty ? "/" : parent) else { return nil }
        return join(realParent, name)
    }

    /// Removes `.`/`..`/double slashes and trailing slashes, purely lexically.
    /// (Unlike `standardizingPath`, this never rewrites `/private/var` to `/var`.)
    public static func normalize(_ path: String) -> String {
        var parts: [Substring] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(component)
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    public static func join(_ base: String, _ name: String) -> String {
        base == "/" ? "/" + name : base + "/" + name
    }

    /// True when `path` equals `ancestor` or lies below it.
    public static func isInside(_ path: String, _ ancestor: String, caseInsensitive: Bool = false) -> Bool {
        let p = caseInsensitive ? path.lowercased() : path
        let a = caseInsensitive ? ancestor.lowercased() : ancestor
        return isInsideFolded(p, a, bothASCII: isASCII(p) && isASCII(a))
    }

    /// M26 P4: `isInside` for two paths already in the same case, without allocating. For ASCII strings a byte
    /// comparison is exactly what String equality means; anything else takes String's own (canonical) operators.
    static func isInsideFolded(_ path: String, _ ancestor: String, bothASCII: Bool) -> Bool {
        guard bothASCII else {
            if ancestor == "/" { return path.hasPrefix("/") }
            return path == ancestor || path.hasPrefix(ancestor + "/")
        }
        let p = path.utf8, a = ancestor.utf8
        let slash: UInt8 = 0x2F
        if a.count == 1, a.first == slash { return p.first == slash }
        guard p.count >= a.count, p.starts(with: a) else { return false }
        return p.count == a.count || p[p.index(p.startIndex, offsetBy: a.count)] == slash
    }

    static func isASCII(_ string: String) -> Bool { string.utf8.allSatisfy { $0 < 0x80 } }

    /// True when `path` lies strictly below `ancestor`.
    public static func isStrictlyInside(_ path: String, _ ancestor: String, caseInsensitive: Bool = false) -> Bool {
        isInside(path, ancestor, caseInsensitive: caseInsensitive)
            && (caseInsensitive ? path.lowercased() != ancestor.lowercased() : path != ancestor)
    }

    /// `errno` of `lstat`, or 0 if the path exists.
    public static func lstatError(_ path: String) -> Int32 {
        var st = stat()
        return lstat(path, &st) == 0 ? 0 : errno
    }

    public static func isPermissionError(_ code: Int32) -> Bool { code == EACCES || code == EPERM }

    /// File systems whose inode numbers and volume UUIDs stay stable across remounts (`statfs` type names).
    public static let trustedFileSystems: Set<String> = ["apfs", "hfs"]

    /// "apfs", "hfs", "exfat", "smbfs"…
    public static func fileSystemType(_ path: String) -> String? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return withUnsafeBytes(of: info.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Persistent volume UUID for `path` when it lives on a trusted file system (APFS or HFS+).
    public static func persistentVolumeUUID(for path: String) -> String? {
        guard let type = fileSystemType(path), trustedFileSystems.contains(type) else { return nil }
        return (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
    }

    /// Confirms a trashed item still matches what Housekeeper moved, tolerating APFS/HFS+ `st_dev` renumbering across remounts.
    public static func matchesTrashedIdentity(trashedPath: String, info: stat, device: UInt64?, inode: UInt64?,
                                              volumeUUID: String?) -> Bool {
        if let inode, UInt64(info.st_ino) != inode { return false }
        if let volumeUUID {
            let parent = (trashedPath as NSString).deletingLastPathComponent
            return persistentVolumeUUID(for: parent.isEmpty ? "/" : parent) == volumeUUID
        }
        if let device { return UInt64(info.st_dev) == device }
        return true
    }
}
