import AppKit
import HousekeepingCore
import os
import ServiceManagement

/// Settings › General › Helper: the privileged helper's state, Install / Repair / Uninstall (only ever from a click),
/// and the route `TrashService` and the admin tasks use. The route holds the helper only while a status check says it
/// is connected, so nothing is ever sent to a helper that doesn't answer. In a development root (HK_ROOT) the helper is
/// never installed, checked or used.
@MainActor @Observable
final class HelperModel {
    enum Status: Equatable {
        /// This copy has no helper (e.g. `swift run`, or a bundle built without it).
        case notInBuild(String)
        case notInstalled
        /// Registered; macOS waits for the user to allow it in System Settings › Login Items.
        case needsApproval
        /// A status check is running.
        case checking
        case connected
        /// Registered and allowed, but it doesn't answer (Repair is offered).
        case notResponding(String)
        /// It answers, but isn't the helper this copy needs (other version, build or copy).
        case needsReinstall(String)
        /// It never answered after Install or Repair, so Housekeeper unregistered it again.
        case installFailed(String)
        /// Installed and allowed, but the bundled helper's signature can't be checked, so Housekeeper doesn't talk to it.
        case unverified
        case unavailable(String)
    }

    private(set) var status: Status = .notInstalled
    private(set) var isWorking = false
    /// The last Install/Repair/Uninstall problem, in macOS's words.
    private(set) var problem: String?
    /// What the helper said about itself at the last good check.
    private(set) var info: HelperStatusInfo?
    var confirmingInstall = false
    var confirmingUninstall = false
    var confirmingRepair = false

    let roots: Roots
    let route: HelperRoute
    let identity = HelperIdentity.current
    private let log = Logger(subsystem: "app.housekeeping", category: "helper")
    @ObservationIgnored private var activationTask: Task<Void, Never>?
    /// Approval was pending after Install/Repair: the post-install check runs once macOS reports it enabled.
    @ObservationIgnored private var awaitingApproval = false
    /// Launch found it registered but broken: offered once, when the app is in front.
    @ObservationIgnored private var pendingOffer: String?

    init(roots: Roots, route: HelperRoute) {
        self.roots = roots
        self.route = route
        route.use(nil)
#if HOUSEKEEPER_DEV
        if let preview = Self.preview(roots) {
            status = preview
            return
        }
#endif
        status = .checking
        Task { await runWorking { await launchCheck() } }
#if HOUSEKEEPER_DEV
        guard !isDevelopmentRoot else { return }
#endif
        activationTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
                self?.applicationBecameActive()
            }
        }
    }

#if HOUSEKEEPER_DEV
    /// Development builds under a fixture root act only on fixture trees; the helper works on real system folders,
    /// so it stays off.
    var isDevelopmentRoot: Bool { roots.isOverridden }
    private var ready: Bool { !isDevelopmentRoot && !isWorking }
#else
    private var ready: Bool { !isWorking }
#endif
    var isOn: Bool { route.isAvailable }
    var canInstall: Bool { ready && status == .notInstalled }
    var canRepair: Bool {
        guard ready else { return false }
        switch status {
        case .notResponding, .needsReinstall, .installFailed: return true
        default: return false
        }
    }
    var canUninstall: Bool {
        guard ready else { return false }
        switch status {
        case .connected, .needsApproval, .unverified, .notResponding, .needsReinstall: return true
        default: return false
        }
    }
    var canCheckAgain: Bool {
        guard ready else { return false }
        switch status {
        case .connected, .notResponding, .needsReinstall: return true
        default: return false
        }
    }
#if HOUSEKEEPER_DEV
    /// Screenshots only (development builds): scroll the section into view (`HK_HELPER_REVEAL=1` under HK_ROOT).
    var revealForScreenshot: Bool {
        isDevelopmentRoot && ProcessInfo.processInfo.environment["HK_HELPER_REVEAL"] == "1"
    }
#endif

    // MARK: Reading the state (read-only)

    private enum RegistrationState { case missing(String), registered(HelperRegistration), unknown }

#if !APP_STORE
    nonisolated private static func service(_ identity: HelperIdentity) -> SMAppService { SMAppService.daemon(plistName: identity.plistName) }

    nonisolated static func registration(_ identity: HelperIdentity) -> HelperRegistration? {
        switch service(identity).status {
        case .notRegistered, .notFound: .notRegistered // never-registered daemons read as "not found"
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        @unknown default: nil
        }
    }
#else
    nonisolated static func registration(_ identity: HelperIdentity) -> HelperRegistration? { .notRegistered }
#endif

    /// What's wrong with this bundle's helper or launchd plist, read once per launch (M26: the bundle doesn't change
    /// while the app runs). Nil = not read yet; `.some(nil)` = the bundle is fine.
    @ObservationIgnored private var layoutProblem: String??

    nonisolated private static func layoutProblem(identity: HelperIdentity) -> String? {
        guard let app = AppIdentity.bundleURL else { return "Run HouseKeeper from its app bundle to use the helper." }
        return HelperBundleLayout.problems(in: app, identity: identity).first
    }

    private func registrationState(_ registration: HelperRegistration?) -> RegistrationState {
        let layout: String?
        if let layoutProblem {
            layout = layoutProblem
        } else {
            layout = Self.layoutProblem(identity: identity)
            layoutProblem = .some(layout)
        }
        if let problem = layout { return .missing(problem) }
        return registration.map(RegistrationState.registered) ?? .unknown
    }

    /// M26: the launch-time read of macOS's state, off the main actor: the bundle's helper and launchd plist are checked
    /// once, then `SMAppService.status` is asked. Only a registered, allowed helper is then messaged (`check`).
    private func launchCheck() async {
        let identity = identity
        let (layout, registration) = await runBlocking { (Self.layoutProblem(identity: identity), Self.registration(identity)) }
        layoutProblem = .some(layout)
        let registered = registeredStatus(registration)
#if HOUSEKEEPER_DEV
        if isDevelopmentRoot {
            return use(registered ?? .unavailable("It's installed on this Mac, but a development copy never talks to it."))
        }
#endif
        if registered == .needsApproval { awaitingApproval = true }
        guard let registered else { return await check(atLaunch: true) }
        use(registered)
    }

    /// The state from macOS alone, asking `SMAppService.status` now (activation, Check Again, after Install / Uninstall).
    private func registeredStatus() -> Status? { registeredStatus(Self.registration(identity)) }

    /// The state from macOS alone (no message to the helper); nil when it's registered and allowed, which only a status
    /// check can turn into connected, not responding or needs reinstall.
    private func registeredStatus(_ registration: HelperRegistration?) -> Status? {
        switch registrationState(registration) {
        case .missing(let reason): .notInBuild(reason)
        case .unknown: .unavailable("macOS reported a state HouseKeeper doesn't know.")
        case .registered(.notRegistered): .notInstalled
        case .registered(.requiresApproval): .needsApproval
        case .registered(.enabled): nil
        }
    }

    /// A client for this flavour's helper, pinned to the helper inside this bundle. Nil when that can't be verified.
    private func makeClient() async -> HelperXPCClient? {
        guard let requirement = await verifiedHelperRequirement() else {
            log.error("the bundled helper's signature can't be verified; not connecting")
            return nil
        }
        return HelperXPCClient.system(identity: identity, helperRequirement: requirement) { [weak self] health in
            Task { @MainActor in self?.observe(health) }
        }
    }

    /// The requirement on the helper this bundle carries, kept once verified (M26: `SecStaticCodeCheckValidity` hashes
    /// the whole helper binary, so it runs off the main actor, and once per launch). Nil = can't be verified.
    @ObservationIgnored private var helperRequirement: String?

    private func verifiedHelperRequirement() async -> String? {
        if let helperRequirement { return helperRequirement }
        let app = AppIdentity.bundleURL
        let requirement = await runBlocking { app.flatMap { HelperCodeRequirement.helperRequirement(appBundle: $0) } }
        helperRequirement = requirement
        return requirement
    }

    private func healthCheck(_ client: HelperXPCClient, probeDeadline: Double) -> HelperHealthCheck {
        let identity = identity
        return HelperHealthCheck(
            registration: { Self.registration(identity) ?? .notRegistered },
            probe: { await runBlocking { client.checkHealth(deadline: probeDeadline) } },
            unregister: { await Self.unregister(identity) })
    }

    nonisolated static func unregister(_ identity: HelperIdentity) async -> String? {
#if !APP_STORE
        do {
            try await service(identity).unregister()
            return nil
        } catch {
            return error.localizedDescription
        }
#else
        nil
#endif
    }

    // MARK: Checks

    /// One status check. At launch, a registered helper that doesn't answer (or isn't this copy's) stays registered,
    /// and Repair is offered once.
    private func check(atLaunch: Bool) async {
        guard let client = await makeClient() else { return use(.unverified) }
        status = .checking
        let outcome = await healthCheck(client, probeDeadline: HelperDeadlines.standard.connect).atLaunch()
        apply(outcome, client: client)
        guard atLaunch else { return }
        switch outcome {
        case .silent(let reason), .needsReinstall(let reason): offerRepair(reason)
        default: break
        }
    }

    /// After register() (Install, Repair, or approval arriving): poll; a helper that never answers is unregistered.
    private func checkAfterRegister() async {
        guard let client = await makeClient() else { return use(.unverified) }
        status = .checking
        apply(await healthCheck(client, probeDeadline: 2).afterRegister(), client: client)
    }

    private func apply(_ outcome: HelperCheckOutcome, client: HelperXPCClient) {
        awaitingApproval = false
        switch outcome {
        case .connected(let info):
            self.info = info
            if !route.isAvailable { log.notice("helper connected (build \(info.build ?? "?", privacy: .public)); admin tasks and system items go through it") }
            status = .connected
            route.use(client)
        case .needsReinstall(let reason):
            use(.needsReinstall(reason))
        case .waitingForApproval:
            awaitingApproval = true
            use(.needsApproval)
        case .notRegistered:
            use(.notInstalled)
        case .silent(let reason):
            use(.notResponding(reason))
        case .silentUnregistered(let reason, let error):
            log.error("helper never answered after registering; unregistered it: \(reason, privacy: .public)")
            if let error { problem = "It couldn't be removed again either: \(error)" }
            use(.installFailed(reason))
        }
    }

    /// Any state but connected: nothing is routed to the helper.
    private func use(_ status: Status) {
        self.status = status
        route.use(nil)
    }

    /// A call through the client found the helper in another state (e.g. it stopped answering mid-batch). Checks report
    /// through `apply`, so this only acts while it's connected.
    private func observe(_ health: HelperHealth) {
        guard status == .connected, !isWorking else { return }
        switch health {
        case .connected: break
        case .notResponding(let reason): use(.notResponding(reason))
        case .needsReinstall(let reason): use(.needsReinstall(reason))
        }
    }

    /// Re-reads macOS's state (read-only). Messages go to the helper only when approval has just arrived.
    private func applicationBecameActive() {
        guard !isWorking, status != .checking else { return }
        if let reason = pendingOffer { return offerRepair(reason) }
        guard let registered = registeredStatus() else {
            if awaitingApproval || status == .needsApproval {
                log.notice("helper approved; checking that it answers")
                Task { await runWorking { await checkAfterRegister() } }
            }
            return // connected, not responding, needs reinstall: unchanged until a check or a call says otherwise
        }
        if registered == .needsApproval { awaitingApproval = true }
        if case .installFailed = status, registered == .notInstalled { return } // keeps its explanation and Repair
        if registered != status { use(registered) }
    }

    private func offerRepair(_ reason: String) {
        guard NSApp.isActive, let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else {
            pendingOffer = reason
            return
        }
        pendingOffer = nil
        HelperRepairOffer.present(reason: reason, on: window) { [weak self] in self?.repair() }
    }

    private func runWorking(_ work: () async -> Void) async {
        isWorking = true
        await work()
        isWorking = false
    }

    // MARK: User actions (each runs only from a click)

    func install() {
        guard canInstall else { return }
        Task { await runWorking { await register(after: nil) } }
    }

    /// Unregister, then register again and check that it answers.
    func repair() {
        guard canRepair else { return }
        Task {
            await runWorking {
                route.use(nil)
                let error = await Self.unregister(identity)
                if let error { log.notice("repair: unregister reported \(error, privacy: .public); registering anyway") }
                try? await Task.sleep(for: .seconds(1)) // let launchd drop the old job
                await register(after: "repair")
            }
        }
    }

    private func register(after action: String?) async {
        problem = nil
#if !APP_STORE
        do {
            try Self.service(identity).register()
            log.notice("helper registered on user click\(action.map { " (\($0))" } ?? "", privacy: .public)")
        } catch {
            problem = HelperRegistrationMessage.text(for: error)
            log.error("helper registration failed: \(error.localizedDescription, privacy: .public)")
            use(registeredStatus() ?? .notResponding(error.localizedDescription))
            return
        }
#endif
        await checkAfterRegister()
    }

    /// A fresh status check (never unregisters).
    func checkAgain() {
        guard canCheckAgain else { return }
        Task { await checkNow() }
    }

    /// Settings' Check Again and the uninstaller's: re-reads macOS's state, then asks the helper if it's registered and
    /// allowed (the post-install check when approval has just arrived).
    func checkNow() async {
        guard ready else { return }
        guard let registered = registeredStatus() else {
            let approved = awaitingApproval || status == .needsApproval
            await runWorking { approved ? await checkAfterRegister() : await check(atLaunch: false) }
            return
        }
        if registered == .needsApproval { awaitingApproval = true }
        if case .installFailed = status, registered == .notInstalled { return }
        if registered != status { use(registered) }
    }

    func uninstall() {
        guard canUninstall else { return }
        isWorking = true
        problem = nil
        route.use(nil)
        Task {
            if let message = await Self.unregister(identity) {
                problem = message
                log.error("helper unregistration failed: \(message, privacy: .public)")
            } else {
                log.notice("helper unregistered on user click")
            }
            isWorking = false
            awaitingApproval = false
            use(registeredStatus() ?? .notResponding("macOS still lists the helper as installed."))
        }
    }

    func openLoginItems() {
#if !APP_STORE
        SMAppService.openSystemSettingsLoginItems()
#endif
    }

#if HOUSEKEEPER_DEV
    // MARK: Screenshots (development builds only)

    /// `HK_HELPER_PREVIEW=<state>` under HK_ROOT shows that state in Settings (display only; nothing is checked or
    /// registered, and the route stays empty).
    private static func preview(_ roots: Roots) -> Status? {
        guard roots.isOverridden, let value = ProcessInfo.processInfo.environment["HK_HELPER_PREVIEW"] else { return nil }
        switch value {
        case "connected": return .connected
        case "checking": return .checking
        case "notResponding": return .notResponding(HelperCallFailure.timedOut(5).message)
        case "needsReinstall": return .needsReinstall("The installed helper comes from build 95 of HouseKeeper; this copy is build 97. It runs from /Applications/Housekeeper.app.")
        case "installFailed": return .installFailed(HelperCallFailure.timedOut(2).message)
        case "needsApproval": return .needsApproval
        default: return nil
        }
    }
#endif
}
