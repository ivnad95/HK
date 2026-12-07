import AppKit
import HousekeepingCore

/// Receives the three Finder Services declared in `Resources/Info.d/20-services.plist`
/// (`NSMessage` = `handleFinderService`, `NSUserData` = the service). It reads file URLs from the
/// pasteboard and hands them to the router, which only navigates. With Finder integration off in
/// Settings, requests are ignored.
@MainActor
final class FinderServiceProvider: NSObject {
    private weak var router: IntegrationRouter?

    init(router: IntegrationRouter) {
        self.router = router
    }

    @objc(handleFinderService:userData:error:)
    func handleFinderService(_ pasteboard: NSPasteboard, userData: String?,
                             error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = Self.fileURLs(on: pasteboard)
        guard let router else {
            error.pointee = "HouseKeeper isn't ready yet." as NSString
            return
        }
        if let problem = router.handleFinderService(userData: userData, urls: urls) {
            error.pointee = problem as NSString
        }
    }

    /// File URLs only (Finder sends `public.file-url` items); anything else is dropped. Core then
    /// resolves file reference URLs (`FinderServiceDecision.fileURLs`).
    static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return (objects as? [URL]) ?? []
    }
}

extension IntegrationRouter {
    /// Decides on a Finder request and navigates. Returns an error string for the Services system,
    /// or nil when the request was taken.
    @discardableResult
    func handleFinderService(userData: String?, urls: [URL]) -> String? {
        let decision = FinderServiceDecision.decide(userData: userData, urls: urls, enabled: isFinderIntegrationOn, roots: roots)
        Self.log.notice("finder service \(userData ?? "-", privacy: .public) with \(urls.count) items: \(String(describing: decision), privacy: .public)")
        switch decision {
        case .ignored:
            return "Finder integration is turned off in HouseKeeper › Settings › General."
        case .unknownService(let name):
            return "HouseKeeper doesn't offer a service called \(name)."
        case .refused(let service, let errors):
            let message = errors.map(\.description).joined(separator: "\n")
            Task { await IntegrationPrompt.inform(title: "HouseKeeper can't open this for “\(service.menuTitle)”", message: message) }
            return message
        case .openFolder(.spaceLens, let folder):
            Task { report(await showInSpaceLens(folder), for: .spaceLens) }
        case .openFolder(_, let folder):
            Task { report(await findDuplicates(in: folder), for: .duplicates) }
        case .openApps(let apps, let refused):
            Task {
                let outcome = await uninstall(apps, refused: refused)
                // Partly refused selections get a note; a full success speaks for itself on screen.
                if !outcome.opened || !refused.isEmpty { report(outcome, for: .uninstall, always: true) }
            }
        }
        return nil
    }

    /// From Finder there is no dialog to answer in, so a refused request gets an alert. Keeping the
    /// current results was the user's own answer, so it needs none.
    private func report(_ outcome: Outcome, for service: FinderService, always: Bool = false) {
        guard outcome.kind != .declined, always || !outcome.opened else { return }
        Task {
            await IntegrationPrompt.inform(title: outcome.opened ? service.menuTitle : "HouseKeeper didn't open “\(service.menuTitle)”",
                                           message: outcome.message)
        }
    }
}
