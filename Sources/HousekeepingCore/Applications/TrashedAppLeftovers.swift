import Foundation

/// Turns the components of an app that was just moved to the Trash into a reviewable result
/// (one category per component kind). Nothing is preselected unless the match is certain.
public enum TrashedAppLeftovers {
    public static func result(appName: String, bundleID: String?, components: [AppComponent],
                              startedAt: Date = Date()) -> ModuleResult {
        let group = CategoryGroup(id: "trashed:\(bundleID ?? appName)", title: "Left by \(appName)", symbol: "trash",
                                  summary: "\(appName) is in the \(TrashWording.name), but these files it kept are still in your Library.")
        let files = components.filter { $0.url != nil && $0.allowedRoot != nil && $0.match != .bundle }
        var categories: [CategoryResult] = []
        for kind in ComponentKind.allCases {
            let matching = files.filter { $0.kind == kind }
            guard !matching.isEmpty else { continue }
            let info = CategoryInfo(
                id: "trashed-\(kind.rawValue)", group: group, title: kind.title, symbol: kind.symbol,
                explanation: "\(kind.title) that \(appName) kept outside its app bundle. The app is already in the \(TrashWording.name), so it no longer uses them. Items matched only by name, shared with other apps, or owned by the system aren't preselected.",
                actionable: true)
            let items = matching.map { component in
                ScanItem(url: component.url!, allowedRoot: component.allowedRoot!, title: component.title,
                         detail: component.detail, allocatedSize: component.allocatedSize,
                         logicalSize: component.allocatedSize, category: info.id, ownerBundleID: bundleID,
                         ownerName: appName, risk: component.risk, isDirectory: PathUtils.isDirectory(component.url!.path),
                         canTrash: component.canTrash)
            }
            categories.append(CategoryResult(info: info, items: items.sorted { $0.allocatedSize > $1.allocatedSize }))
        }
        return ModuleResult(module: .applications, categories: categories, startedAt: startedAt, finishedAt: Date())
    }
}
