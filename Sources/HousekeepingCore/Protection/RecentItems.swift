import Foundation

public enum RecentListKind: String, Sendable, CaseIterable, Codable {
    case applications, documents, servers

    public var title: String {
        switch self {
        case .applications: "Recent apps"
        case .documents: "Recent documents"
        case .servers: "Recent servers"
        }
    }

    public var symbol: String {
        switch self {
        case .applications: "app.badge"
        case .documents: "doc.text"
        case .servers: "server.rack"
        }
    }

    var listNames: [String] {
        switch self {
        case .applications: ["RecentApplications"]
        case .documents: ["RecentDocuments"]
        case .servers: ["RecentServers", "RecentHosts"]
        }
    }
}

/// One recent-items list (the Apple menu's Recent Items, per-app Open Recent menus).
public struct RecentList: Identifiable, Sendable, Hashable {
    public var id: String { kind.rawValue }
    public let kind: RecentListKind
    public let files: [TrashRequest]
    public let bytes: Int64
    public let itemCount: Int?

    public var countText: String {
        files.isEmpty ? "0 items" : itemCount.map { PrivacyCounters.phrase($0, "item") } ?? "Couldn't be counted"
    }
    public var canSelect: Bool { !files.isEmpty && itemCount != 0 }

    public static let note = "macOS may keep showing the old entries until you log out and back in."
}

public struct RecentItemsReport: Sendable {
    public var lists: [RecentList] = []
    public var needsFullDiskAccess = false
    public init() {}
}

/// Reads `~/Library/Application Support/com.apple.sharedfilelist` (sfl2/sfl3/sfl4). Read-only.
enum RecentItemsScanner {
    static let prefix = "com.apple.LSSharedFileList."

    static func scan(roots: Roots) -> RecentItemsReport {
        var report = RecentItemsReport()
        let root = roots.home("Library/Application Support/com.apple.sharedfilelist")
        let entries: [ListedEntry]
        switch DirectoryListing.list(root) {
        case .success(let listed): entries = listed
        case .failure(let error):
            report.needsFullDiskAccess = error.code == .EPERM || error.code == .EACCES
            report.lists = RecentListKind.allCases.map { RecentList(kind: $0, files: [], bytes: 0, itemCount: 0) }
            return report
        }
        let perApp = root.appendingPathComponent(prefix + "ApplicationRecentDocuments")
        for kind in RecentListKind.allCases {
            var files = entries.filter { entry in
                !entry.isDirectory && kind.listNames.contains { entry.name.hasPrefix(prefix + $0 + ".sfl") }
            }.map(\.url)
            var counted = newestVersions(files)
            if kind == .documents, case .success(let apps) = DirectoryListing.list(perApp) {
                let appFiles = apps.filter { !$0.isDirectory && $0.name.contains(".sfl") }.map(\.url)
                files += appFiles
                counted += newestVersions(appFiles)
            }
            let counts = counted.map(PrivacyCounters.sharedFileList)
            let total: Int? = counts.contains { $0 == nil } ? nil : counts.reduce(0) { $0 + ($1 ?? 0) }
            let requests = files.map { TrashRequest(url: $0, allowedRoot: root) }
            let bytes = FileWalker().measure(files).reduce(Int64(0)) { $0 + $1.allocated }
            report.lists.append(RecentList(kind: kind, files: requests, bytes: bytes, itemCount: files.isEmpty ? 0 : total))
        }
        return report
    }

    /// For `X.sfl2`, `X.sfl3`, `X.sfl4` keep only the newest format (the one macOS reads).
    static func newestVersions(_ files: [URL]) -> [URL] {
        var newest: [String: URL] = [:]
        for file in files {
            let stem = file.deletingPathExtension().lastPathComponent
            if let current = newest[stem], current.pathExtension >= file.pathExtension { continue }
            newest[stem] = file
        }
        return newest.values.sorted { $0.path < $1.path }
    }
}
