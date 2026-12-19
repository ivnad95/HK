import Foundation

/// What uninstalling one app moves to the Trash: the bundle plus the selected components,
/// each confined to the folder it was found in. Package receipts aren't files; they are
/// collected separately so the user can forget them afterwards (administrator, on click).
public struct UninstallPlan: Sendable, Identifiable {
    public var id: String { app.id }
    public let app: AppRecord
    /// Selected, movable components other than the bundle.
    public let components: [AppComponent]
    /// Selected package receipt IDs.
    public let receipts: [String]

    /// Nil for apps that can never be removed (part of macOS, Housekeeper itself).
    public init?(app: AppRecord, components: [AppComponent], selected: Set<String>) {
        guard app.canUninstall else { return nil }
        self.app = app
        let chosen = components.filter { selected.contains($0.id) && $0.kind != .binaries }
        self.components = chosen.filter { $0.canTrash && $0.url != nil && $0.allowedRoot != nil }
        receipts = chosen.compactMap(\.packageID)
    }

    /// The default selection for an app: everything certain and movable.
    public static func recommendedSelection(_ components: [AppComponent]) -> Set<String> {
        Set(components.filter(\.isRecommended).map(\.id))
    }

    /// Bundle first, then components. Every request carries its own allowed root.
    public var requests: [TrashRequest] {
        [TrashRequest(url: app.url, allowedRoot: app.allowedRoot)]
            + components.compactMap { component in
                guard let url = component.url, let root = component.allowedRoot else { return nil }
                return TrashRequest(url: url, allowedRoot: root)
            }
    }

    public var estimatedBytes: Int64 { app.allocatedSize + components.reduce(0) { $0 + $1.allocatedSize } }
    /// Part of `estimatedBytes` that may stay on disk after the Trash is emptied (clones, other hard links).
    public var sharedBytes: Int64 { components.reduce(0) { $0 + $1.sharedSize } }
    public var itemCount: Int { 1 + components.count }
}

/// Result of uninstalling one or more apps.
public struct UninstallOutcome: Sendable {
    public let trash: TrashOutcome
    /// Apps whose bundle went to the Trash.
    public let removedApps: [AppRecord]
    /// Receipts of removed apps the user chose; offered as "Forget receipts…" afterwards.
    public let receiptsToForget: [String]

    public init(plans: [UninstallPlan], trash: TrashOutcome) {
        self.trash = trash
        let moved = Set(trash.moved.map(\.original))
        let removed = plans.filter { moved.contains(PathUtils.location($0.app.url.path) ?? $0.app.url.path) }
        removedApps = removed.map(\.app)
        receiptsToForget = removed.flatMap(\.receipts)
    }
}

extension TrashService {
    /// Moves every plan's bundle and components to the Trash in one batch (one Undo).
    /// Each bundle goes first; if it can't be moved, that app's files are left in place too,
    /// so an app that stays installed never loses its settings. The caller must have quit the apps.
    public func uninstall(_ plans: [UninstallPlan],
                          progress: (@Sendable (_ done: Int, _ total: Int, _ current: String) -> Void)? = nil) -> UninstallOutcome {
        let batch = UUID()
        let total = plans.reduce(0) { $0 + $1.itemCount }
        var done = 0
        var moved: [LedgerEntry] = []
        var failures: [TrashFailure] = []
        for plan in plans {
            let bundle = TrashRequest(url: plan.app.url, allowedRoot: plan.app.allowedRoot)
            let files = Self.removingNested(Array(plan.requests.dropFirst()))
            var bundleMoved = false
            for request in [bundle] + files {
                progress?(done, total, request.url.path)
                done += 1
                if request != bundle && !bundleMoved {
                    failures.append(TrashFailure(path: request.url.path,
                                                 reason: "Left in place because \(plan.app.name) itself couldn't be moved."))
                    continue
                }
                do {
                    moved.append(try moveToTrash(request.url, within: request.allowedRoot, module: .applications, batch: batch))
                    if request == bundle { bundleMoved = true }
                } catch {
                    failures.append(TrashFailure(path: request.url.path, reason: error.description))
                }
            }
        }
        progress?(total, total, "")
        return UninstallOutcome(plans: plans, trash: TrashOutcome(batch: batch, moved: moved, failures: failures))
    }
}
