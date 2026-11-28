#if HOUSEKEEPER_DEV // Development builds only: the whole file is left out of release builds.
import AppKit
import HousekeepingCore

/// Screenshot steps (`HK_AUTOPILOT=integrations:<step>`), development only. Each one sends a real
/// Services request (a private pasteboard through the provider's Objective-C entry point) for a
/// fixture folder or app, so the shot shows exactly what Finder would open. None of them acts, and
/// they refuse to run without a development root.
///   integrations:space-lens   Show in Space Lens        ~/Library
///   integrations:duplicates   Find Duplicates in …      ~/Developer/site
///   integrations:uninstall    Uninstall with …          /Applications/Inkwell.app
///   integrations:refused      Uninstall with …          ~/Documents (not an app: alert)
@MainActor
enum IntegrationsAutopilot {
    static func schedule(router: IntegrationRouter) {
        guard let step = ProcessInfo.processInfo.environment["HK_AUTOPILOT"], step.hasPrefix("integrations:") else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.2)) // the main window and the shell autopilot go first
            run(String(step.dropFirst("integrations:".count)), router: router)
        }
    }

    static func run(_ step: String, router: IntegrationRouter) {
        let roots = router.roots
        guard roots.isOverridden else {
            IntegrationRouter.log.error("autopilot '\(step, privacy: .public)' refused: HK_ROOT is not set")
            return
        }
        let request: (FinderService, URL)? = switch step {
        case "space-lens": (.spaceLens, roots.home("Library"))
        case "duplicates": (.duplicates, roots.home("Developer/site"))
        case "uninstall": (.uninstall, roots.path("/Applications/Inkwell.app"))
        case "refused": (.uninstall, roots.home("Documents"))
        default: nil
        }
        guard let (service, url) = request, let provider = router.services else {
            IntegrationRouter.log.error("autopilot: unknown integrations step \(step, privacy: .public)")
            return
        }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        var problem: NSString?
        withUnsafeMutablePointer(to: &problem) { pointer in
            provider.handleFinderService(pasteboard, userData: service.rawValue, error: AutoreleasingUnsafeMutablePointer(pointer))
        }
        IntegrationRouter.log.notice("autopilot \(step, privacy: .public): \((problem as String?) ?? "taken", privacy: .public)")
    }
}
#endif
