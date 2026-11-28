import Darwin
import Foundation

/// Groups project-scoped Cleanup items (`projectDependencies`, `xcodeBuildData`) by canonical project root.
public struct ProjectGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let lastActivity: Date?
    public let isActiveWork: Bool
    public let activeWorkReason: String?
    public let totalBytes: Int64
    public let selectedBytes: Int64
    public let items: [ScanItem]
}

public struct ProjectReviewIndex: Sendable {
    public let groups: [ProjectGroup]
    public let ungrouped: [ScanItem]

    public static let empty = ProjectReviewIndex(items: [])

    public init(items: [ScanItem], work: WorkSignals = WorkSignals(), selection: Set<String>? = nil) {
        var seenIDs: Set<String> = []
        var seenCanonical: Set<String> = []
        var byProject: [String: [ScanItem]] = [:]
        var ungrouped: [ScanItem] = []

        for rawItem in items {
            guard seenIDs.insert(rawItem.id).inserted else { continue }
            let canonicalItem = PathUtils.resolvePartially(PathUtils.normalize(rawItem.url.path))
            guard seenCanonical.insert(canonicalItem).inserted else { continue }
            guard !Self.isSymlinkOrUnreadable(rawItem) else { continue }

            let item = Self.normalizedSelection(rawItem, work: work)
            guard let rawProject = item.project, !rawProject.isEmpty else {
                ungrouped.append(item)
                continue
            }
            let root = Self.canonicalProjectRoot(rawProject)
            byProject[root, default: []].append(item)
        }

        let groups: [ProjectGroup] = byProject.map { root, projectItems in
            let sortedItems = projectItems.sorted {
                if $0.allocatedSize != $1.allocatedSize { return $0.allocatedSize > $1.allocatedSize }
                return $0.url.path < $1.url.path
            }
            let activity = work.activity(for: root) ?? sortedItems.lazy.compactMap { Self.workNoteReason($0.detail) }.first
            let isActive = activity != nil
            let normalizedItems = sortedItems.map { item -> ScanItem in
                guard isActive, item.canTrash else { return item }
                var copy = item
                copy.risk = .review
                copy.selected = false
                if copy.detail == nil, let activity { copy.detail = WorkInProgress.note(activity) }
                return copy
            }
            let name = (root as NSString).lastPathComponent
            let totalBytes = normalizedItems.reduce(0) { $0 + $1.allocatedSize }
            let selectedBytes = normalizedItems.reduce(Int64(0)) { sum, item in
                let isSelected = selection.map { item.canTrash && $0.contains(item.id) }
                    ?? (item.canTrash && item.selected && item.risk != .review && !isActive)
                return isSelected ? sum + item.allocatedSize : sum
            }
            return ProjectGroup(
                id: root,
                name: name.isEmpty ? root : name,
                path: root,
                lastActivity: normalizedItems.compactMap(\.lastUsed).max(),
                isActiveWork: isActive,
                activeWorkReason: activity,
                totalBytes: totalBytes,
                selectedBytes: selectedBytes,
                items: normalizedItems
            )
        }.sorted {
            if $0.totalBytes != $1.totalBytes { return $0.totalBytes > $1.totalBytes }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        self.groups = groups
        self.ungrouped = ungrouped.sorted {
            if $0.allocatedSize != $1.allocatedSize { return $0.allocatedSize > $1.allocatedSize }
            return $0.url.path < $1.url.path
        }
    }

    public static func canonicalProjectRoot(_ project: String) -> String {
        let normalized = PathUtils.normalize(project)
        let folder = WorkInProgress.xcodeProjectFolder(normalized)
        return PathUtils.resolvePartially(PathUtils.normalize(folder))
    }

    private static func normalizedSelection(_ item: ScanItem, work: WorkSignals) -> ScanItem {
        var copy = item
        if let activity = work.activity(for: item.project ?? item.url.path), copy.canTrash {
            copy.risk = .review
            copy.selected = false
            if copy.detail == nil { copy.detail = WorkInProgress.note(activity) }
        } else if !copy.canTrash || copy.risk == .review {
            copy.selected = false
        }
        return copy
    }

    private static func workNoteReason(_ detail: String?) -> String? {
        guard let detail, detail.hasSuffix(" · not ticked") else { return nil }
        return String(detail.dropLast(" · not ticked".count))
    }

    private static func isSymlinkOrUnreadable(_ item: ScanItem) -> Bool {
        var st = stat()
        guard lstat(item.url.path, &st) == 0 else {
            return PathUtils.isPermissionError(errno)
        }
        if (st.st_mode & S_IFMT) == S_IFLNK { return true }
        if (st.st_mode & S_IFMT) == S_IFDIR, access(item.url.path, R_OK | X_OK) != 0 {
            return PathUtils.isPermissionError(errno)
        }
        return false
    }
}
