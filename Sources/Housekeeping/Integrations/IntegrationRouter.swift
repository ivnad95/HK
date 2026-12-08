import AppIntents
import AppKit
import HousekeepingCore
import os
import SwiftUI

/// Opens Housekeeper where Finder Services and Shortcuts point (SPEC §2.5, §2.9): Space Lens on a
/// folder, My Clutter's duplicates in a folder, the uninstaller with apps selected, Smart Care.
///
/// It only navigates, preselects and starts read-only scans. It never moves, quits or changes
/// anything: every removal still needs the module's own button and confirmation sheet.
@MainActor @Observable
final class IntegrationRouter {
    /// What a request led to, in words for a Shortcuts dialog or a Finder alert.
    struct Outcome: Equatable {
        enum Kind: Equatable { case opened, declined, refused }
        let kind: Kind
        let message: String
        var opened: Bool { kind == .opened }

        init(opened: Bool, message: String) {
            kind = opened ? .opened : .refused
            self.message = message
        }

        /// The user chose to keep what was on screen.
        static func declined(_ message: String) -> Outcome {
            Outcome(kind: .declined, message: message)
        }

        private init(kind: Kind, message: String) {
            self.kind = kind
            self.message = message
        }
    }

    static let log = Logger(subsystem: "app.housekeeping", category: "integrations")
    /// The running router, for App Intents (they run in this process).
    static weak var current: IntegrationRouter?

    let roots: Roots
    @ObservationIgnored private weak var host: AppModel?
    /// Strong reference: `NSApp.servicesProvider` doesn't retain its object.
    @ObservationIgnored private(set) var services: FinderServiceProvider?
    /// Bumped per My Clutter request, so a late scan never opens an older request's review.
    @ObservationIgnored private var clutterRequest = 0

    init(host: AppModel) {
        self.host = host
        roots = host.roots
    }

    /// Registers the Services provider. The system's lists of our Services and App Shortcuts are refreshed later,
    /// by `scheduleSystemRegistrations()` (M26: after first paint, and only when the build or location changed).
    func start() {
        Self.current = self
        let provider = FinderServiceProvider(router: self)
        services = provider
        NSApplication.shared.servicesProvider = provider
#if HOUSEKEEPER_DEV
        IntegrationsAutopilot.schedule(router: self)
#endif
    }

    /// How long after first paint the refresh runs: the window is up and settled first.
    private static let registrationDelay: Duration = .seconds(1)

    /// The build and bundle path the lists were last refreshed for (UserDefaults); nil outside a bundle (`swift run`).
    private static let registeredForKey = "IntegrationsRegisteredFor"
    private static var registrationStamp: String? {
        guard let app = AppIdentity.bundleURL else { return nil }
        return "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")|\(app.path)"
    }

    /// Refreshes the system's lists of our Services and App Shortcuts (`NSUpdateDynamicServices`,
    /// `updateAppShortcutParameters`) a moment from now, unless this build at this path did it already. Development
    /// builds skip the refresh under a development root, so builds under test never change what Finder or Shortcuts
    /// offer on this Mac.
    func scheduleSystemRegistrations() {
#if HOUSEKEEPER_DEV
        if roots.isOverridden {
            Self.log.notice("development root: skipping NSUpdateDynamicServices and App Shortcuts refresh")
            return
        }
#endif
        let stamp = Self.registrationStamp
        if let stamp, UserDefaults.standard.string(forKey: Self.registeredForKey) == stamp { return }
        Task { @MainActor in
            try? await Task.sleep(for: Self.registrationDelay)
            NSUpdateDynamicServices()
            HousekeepingShortcuts.updateAppShortcutParameters()
            UserDefaults.standard.set(stamp, forKey: Self.registeredForKey)
            Self.log.notice("services and App Shortcuts refreshed for \(stamp ?? "no bundle", privacy: .public)")
        }
    }

    /// Waits briefly for the app to finish launching (an intent can arrive first).
    static func ready() async -> IntegrationRouter? {
        for _ in 0..<50 {
            if let current { return current }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return current
    }

    var isFinderIntegrationOn: Bool { host?.settings.finderIntegration ?? false }

    // MARK: Space Lens

    func showInSpaceLens(_ folder: URL) async -> Outcome {
        guard let host, let lens = host.spaceLens else { return Self.notReady }
        let name = Self.name(folder)
        present(.spaceLens)
        if lens.phase == .map, let scanned = lens.scannedTarget, Self.same(scanned.url, folder) {
            return Outcome(opened: true, message: "Space Lens is showing \(name).")
        }
        switch lens.phase {
        case .acting:
            return Self.busy("Space Lens")
        case .scanning:
            guard await IntegrationPrompt.confirm(
                title: "Stop the current scan and map \(name)?",
                message: "Space Lens is still scanning. Mapping \(name) instead discards what it has found so far.",
                action: "Map \(name)") else { return Self.kept("Space Lens") }
            lens.stopScan()
        case .map, .summary:
            guard await IntegrationPrompt.confirm(
                title: "Replace the current map with \(name)?",
                message: "Space Lens closes its current results. Anything already moved to the \(TrashWording.name) can still be put back from History.",
                action: "Map \(name)") else { return Self.kept("Space Lens") }
        case .landing:
            break
        }
        guard lens.phase != .acting else { return Self.busy("Space Lens") }
        lens.isReviewing = false
        lens.useFolder(folder)
        if let error = lens.targetError { return Outcome(opened: false, message: error) }
        lens.startScan()
        Self.log.notice("space lens opened on \(folder.path, privacy: .public)")
        return Outcome(opened: true, message: "Space Lens is mapping \(name). Nothing is changed by scanning.")
    }

    // MARK: My Clutter duplicates

    func findDuplicates(in folder: URL) async -> Outcome {
        guard let host, let clutter = host.clutter, let flow = host.flow(.myClutter) else { return Self.notReady }
        let name = Self.name(folder)
        present(.myClutter)
        switch flow.phase {
        case .acting:
            return Self.busy("Clutter")
        case .scanning:
            guard await IntegrationPrompt.confirm(
                title: "Stop the current scan and look in \(name)?",
                message: "Clutter is still scanning. Looking in \(name) instead discards what it has found so far.",
                action: "Look in \(name)") else { return Self.kept("Clutter") }
            flow.stopScan()
        case .results, .review, .summary:
            guard await IntegrationPrompt.confirm(
                title: "Replace the current results with \(name)?",
                message: "Clutter closes its current results. Anything already moved to the \(TrashWording.name) can still be put back from History.",
                action: "Look in \(name)") else { return Self.kept("Clutter") }
        case .landing:
            break
        }
        guard flow.phase != .acting else { return Self.busy("Clutter") }
        clutter.setTarget(folder)
        if let error = clutter.targetError { return Outcome(opened: false, message: error) }
        flow.pendingTrash = nil
        flow.startOver()
        flow.startScan()
        clutterRequest += 1
        let request = clutterRequest
        Task { await openDuplicatesWhenScanned(flow, request: request) }
        Self.log.notice("my clutter opened on \(folder.path, privacy: .public)")
        return Outcome(opened: true, message: "Clutter is looking for duplicates in \(name). You choose what to remove.")
    }

    /// Shows the duplicate sets once this request's scan is done (results stay when there are none).
    private func openDuplicatesWhenScanned(_ flow: ModuleFlow, request: Int) async {
        while flow.phase == .scanning, request == clutterRequest { try? await Task.sleep(for: .milliseconds(200)) }
        guard request == clutterRequest, flow.phase == .results,
              let group = flow.result?.groups.first(where: { $0.id == ClutterCatalog.duplicates.id }),
              !flow.items(in: group).isEmpty else { return }
        flow.review(group: group)
    }

    // MARK: Uninstaller

    /// Shows the uninstaller with these apps selected and their files listed. The user still clicks
    /// Uninstall and confirms; nothing is quit or moved from here.
    func uninstall(_ apps: [URL], refused: [IntegrationTargetError] = []) async -> Outcome {
        guard let host, let applications = host.applications else { return Self.notReady }
        present(.applications)
        guard let selected = await applications.prepareUninstall(paths: apps.map(\.path)) else {
            return Outcome(opened: false, message: "The uninstaller is busy with another uninstall. Finish it in HouseKeeper, then try again.")
        }
        let chosen = Set(selected.map { PathUtils.realPath($0.url.path) ?? $0.url.path })
        var notes = refused.map(\.description)
        for url in apps where !chosen.contains(PathUtils.realPath(url.path) ?? url.path) {
            let listed = applications.uninstaller.apps.first { (PathUtils.realPath($0.url.path) ?? $0.url.path) == (PathUtils.realPath(url.path) ?? url.path) }
            let reason = listed?.lockReason.map { "\(Self.name(url)) can't be uninstalled: \($0)." }
                ?? "\(Self.name(url)) isn't in the uninstaller's list."
            notes.append(reason)
        }
        Self.log.notice("uninstaller opened with \(selected.count) apps, \(notes.count) refused")
        guard !selected.isEmpty else { return Outcome(opened: false, message: notes.joined(separator: " ")) }
        let names = ListFormatter.localizedString(byJoining: selected.map(\.name))
        let lead = "\(names) \(selected.count == 1 ? "is" : "are") selected in the uninstaller with \(selected.count == 1 ? "its" : "their") files listed. Review them, then click Uninstall to confirm."
        return Outcome(opened: true, message: ([lead] + notes).joined(separator: " "))
    }

    /// Shortcuts: one app by its bundle path, validated like a Finder request.
    func uninstall(appAt path: String) async -> Outcome {
        let targets = IntegrationTargets(roots: roots).apps(from: [URL(fileURLWithPath: path)])
        guard !targets.accepted.isEmpty else {
            return Outcome(opened: false, message: targets.refused.map(\.description).joined(separator: " "))
        }
        return await uninstall(targets.accepted, refused: targets.refused)
    }

    // MARK: Smart Care

    func runSmartCare() -> Outcome {
        guard let host, let flow = host.flow(.smartCare) else { return Self.notReady }
        let wasIdle = flow.phase == .landing
        if let companion = host.companion {
            companion.runSmartCare(host: host)
        } else {
            present(.smartCare)
            if wasIdle { flow.startScan() }
        }
        return Outcome(opened: wasIdle, message: wasIdle
            ? "Smart Care is scanning. Nothing is cleaned until you review and confirm."
            : "Smart Care already has a scan open in HouseKeeper.")
    }

    // MARK: Window and helpers

    /// Brings the main window forward on the module (the menu-bar companion knows how to reopen it).
    func present(_ module: ModuleID) {
        guard let host else { return }
        host.showModule(module)
        if let companion = host.companion {
            companion.showMainWindow()
        } else {
            NSApp.activate()
        }
        // Activation is cooperative (macOS 14+): when the app in front doesn't hand over focus, still
        // put the window in front so the request visibly opened. One click on it activates Housekeeper.
        if !NSApp.isActive, let window = NSApp.windows.first(where: { CompanionModel.isMainWindow($0) && $0.isVisible }) {
            window.orderFrontRegardless()
        }
    }

    private static let notReady = Outcome(opened: false, message: "HouseKeeper isn't ready yet. Try again in a moment.")

    private static func busy(_ module: String) -> Outcome {
        Outcome(opened: false, message: "\(module) is moving items to the \(TrashWording.name). Try again when it's done.")
    }

    private static func kept(_ module: String) -> Outcome {
        .declined("\(module) kept its current results.")
    }

    static func name(_ url: URL) -> String { "“\(url.lastPathComponent)”" }

    static func same(_ lhs: URL, _ rhs: URL) -> Bool {
        (PathUtils.realPath(lhs.path) ?? lhs.path) == (PathUtils.realPath(rhs.path) ?? rhs.path)
    }
}
