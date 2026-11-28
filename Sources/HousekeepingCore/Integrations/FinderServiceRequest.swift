import Foundation

/// What to do with one Finder Services request. Deciding is pure; the app only navigates on
/// `.open` and never acts on any outcome.
public enum FinderServiceDecision: Equatable, Sendable {
    /// Finder integration is off in Settings: the request is ignored.
    case ignored
    case unknownService(String)
    case refused(FinderService, [IntegrationTargetError])
    case openFolder(FinderService, URL)
    /// Apps to show in the uninstaller; `refused` lists the ones it can't show.
    case openApps([URL], refused: [IntegrationTargetError])

    public static func decide(userData: String?, urls: [URL], enabled: Bool, roots: Roots) -> FinderServiceDecision {
        guard enabled else { return .ignored }
        let urls = fileURLs(urls)
        guard let service = userData.flatMap(FinderService.init(rawValue:)) else { return .unknownService(userData ?? "") }
        let targets = IntegrationTargets(roots: roots)
        switch service.expects {
        case .folder:
            switch targets.folder(from: urls) {
            case .success(let folder): return .openFolder(service, folder)
            case .failure(let error): return .refused(service, [error])
            }
        case .apps:
            let apps = targets.apps(from: urls)
            return apps.accepted.isEmpty ? .refused(service, apps.refused) : .openApps(apps.accepted, refused: apps.refused)
        }
    }

    /// Pasteboard URLs as plain path URLs: file reference URLs (`file:///.file/id=…`) are resolved;
    /// one that can't be resolved, and anything that isn't a file, is dropped. (An unresolved
    /// reference has an empty path, which must never be read as `/`.)
    public static func fileURLs(_ urls: [URL]) -> [URL] {
        urls.compactMap { url in
            guard url.isFileURL else { return nil }
            let resolved = (url as NSURL).isFileReferenceURL() ? (url as NSURL).filePathURL : url
            guard let resolved, !resolved.path.isEmpty else { return nil }
            return resolved
        }
    }
}
