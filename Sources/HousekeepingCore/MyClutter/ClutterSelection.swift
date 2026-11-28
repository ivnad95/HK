import Darwin
import Foundation

/// Selection rules for duplicate sets and similar-image groups.
public enum ClutterSelection {
    /// Enforces "never select every member of a set" on a proposed selection.
    ///
    /// For each set whose members would all be selected, one member is unselected again: the
    /// best keeper among the members that this change added (so a click on the last copy is
    /// refused), or the set's keeper when nothing was added. Members missing from `present`
    /// (already moved to the Trash) don't count; a set with one remaining member can't have
    /// that member selected.
    public static func constrain(old: Set<String>, proposed: Set<String>, sets: [ClutterSet],
                                 present: Set<String>? = nil) -> Set<String> {
        var result = proposed
        for set in sets {
            let members = present.map { present in set.members.filter(present.contains) } ?? set.members
            guard !members.isEmpty, members.allSatisfy(result.contains) else { continue }
            let added = members.filter { !old.contains($0) }
            // Members are ordered best keeper first.
            if let release = (added.isEmpty ? members : added).first { result.remove(release) }
        }
        return result
    }

    /// True when every set still has at least one unselected member.
    public static func keepsOneOfEach(_ selection: Set<String>, sets: [ClutterSet], present: Set<String>? = nil) -> Bool {
        sets.allSatisfy { set in
            let members = present.map { present in set.members.filter(present.contains) } ?? set.members
            return members.isEmpty || members.contains { !selection.contains($0) }
        }
    }
}

/// Which duplicate copy to keep, and which copies may be preselected.
struct KeepPolicy: Sendable {
    /// Never auto-selected: ~/Pictures and ~/Documents (open-question default #3), plus ~/Library.
    let protectedFolders: [(path: String, reason: String)]
    /// Working trees of code projects: removing one copy of a file there can break a build.
    let repositories: Set<String>

    init(roots: Roots, repositories: [String] = []) {
        var folders: [(String, String)] = []
        for (relative, reason) in [("Pictures", "In Pictures"), ("Documents", "In Documents"), ("Library", "In Library")] {
            let logical = PathUtils.normalize(roots.home(relative).path)
            folders.append((logical, reason))
            let resolved = PathUtils.resolvePartially(logical)
            if resolved != logical { folders.append((resolved, reason)) }
        }
        protectedFolders = folders
        self.repositories = Set(repositories)
    }

    /// Why a copy at `path` must never be preselected, or nil when it may be.
    func reason(_ path: String) -> String? {
        if let folder = protectedFolders.first(where: { PathUtils.isInside(path, $0.path, caseInsensitive: true) }) {
            return folder.reason + ": never preselected"
        }
        guard !repositories.isEmpty else { return nil }
        var folder = (path as NSString).deletingLastPathComponent
        while folder.count > 1 {
            if repositories.contains(folder) { return "In a code project: never preselected" }
            folder = (folder as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// Oldest copy first: creation date, then modification date, then path.
    static func keepFirst(_ lhs: DuplicateCopy, _ rhs: DuplicateCopy) -> Bool {
        if lhs.created != rhs.created { return lhs.created < rhs.created }
        if lhs.file.modified != rhs.file.modified { return lhs.file.modified < rhs.file.modified }
        return lhs.file.path < rhs.file.path
    }
}

extension ClutterSelection {
    /// Act-time safety net, run right before moving: a selected member of a set may only go if at
    /// least one *unselected* member still exists on disk with its scanned size. When none does
    /// (for example the kept copy was deleted elsewhere after the scan), every selected member of
    /// that set is held back. Returns the held-back IDs (paths).
    public static func heldBack(selected: Set<String>, sets: [ClutterSet], sizes: [String: Int64],
                                stillThere: (String, Int64?) -> Bool = fileMatches) -> Set<String> {
        var held = Set<String>()
        for set in sets {
            let chosen = set.members.filter(selected.contains)
            guard !chosen.isEmpty else { continue }
            let survivors = set.members.filter { !selected.contains($0) && stillThere($0, sizes[$0]) }
            if survivors.isEmpty { held.formUnion(chosen) }
        }
        return held
    }

    /// A regular file at `path` (not a link), with the expected logical size when one is known.
    public static func fileMatches(_ path: String, _ size: Int64?) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return false }
        return size.map { Int64(info.st_size) == $0 } ?? true
    }
}
