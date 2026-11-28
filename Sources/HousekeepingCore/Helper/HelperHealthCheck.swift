import Foundation

/// What macOS says about the helper's registration (`SMAppService.Status`, read-only).
public enum HelperRegistration: Sendable, Equatable {
    case notRegistered
    /// Registered; launchd won't start it until the user allows it in System Settings › Login Items.
    case requiresApproval
    case enabled
}

public enum HelperCheckOutcome: Sendable, Equatable {
    case connected(HelperStatusInfo)
    case needsReinstall(String)
    case waitingForApproval
    case notRegistered
    /// Registered and allowed, but it never answered (launch check: kept, Repair is offered).
    case silent(String)
    /// Registered and allowed, but it never answered after Install or Repair, so it was unregistered again: launchd
    /// stops trying to start it. `unregisterError` when that failed as well.
    case silentUnregistered(reason: String, unregisterError: String?)
}

/// The helper's health checks as a state machine over injected effects, so tests drive it without launchd:
/// - after `register()` (Install, Repair, or approval arriving): poll `status` for up to `budget` seconds; if it never
///   answers, `unregister()` automatically, so a helper launchd can't start isn't retried all night;
/// - at launch: one check; a silent helper is reported (Settings offers Repair), not removed.
public struct HelperHealthCheck: Sendable {
    public var budget: Double
    public var interval: Double
    let registration: @Sendable () async -> HelperRegistration
    let probe: @Sendable () async -> HelperHealth
    /// Nil on success, otherwise macOS's message.
    let unregister: @Sendable () async -> String?
    let now: @Sendable () -> Double
    let sleep: @Sendable (Double) async -> Void

    public init(budget: Double = 10, interval: Double = 1,
                registration: @escaping @Sendable () async -> HelperRegistration,
                probe: @escaping @Sendable () async -> HelperHealth,
                unregister: @escaping @Sendable () async -> String?,
                now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime },
                sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) {
        self.budget = budget
        self.interval = interval
        self.registration = registration
        self.probe = probe
        self.unregister = unregister
        self.now = now
        self.sleep = sleep
    }

    public func afterRegister() async -> HelperCheckOutcome {
        switch await registration() {
        case .notRegistered: return .notRegistered
        case .requiresApproval: return .waitingForApproval
        case .enabled: break
        }
        let deadline = now() + budget
        var reason = "It didn't answer."
        while true {
            switch await probe() {
            case .connected(let info): return .connected(info)
            case .needsReinstall(let why): return .needsReinstall(why)
            case .notResponding(let why): reason = why
            }
            guard now() + interval < deadline else { break }
            await sleep(interval)
        }
        return .silentUnregistered(reason: reason, unregisterError: await unregister())
    }

    public func atLaunch() async -> HelperCheckOutcome {
        switch await registration() {
        case .notRegistered: return .notRegistered
        case .requiresApproval: return .waitingForApproval
        case .enabled: break
        }
        switch await probe() {
        case .connected(let info): return .connected(info)
        case .needsReinstall(let why): return .needsReinstall(why)
        case .notResponding(let why): return .silent(why)
        }
    }
}
