import Foundation

/// Before an uninstall moves anything: how each item would leave (as this account, through the helper, or not at all),
/// so items that need a helper that isn't connected show up front ("Needs the helper") instead of failing, or waiting,
/// halfway through. Read-only; the helper is asked for its status only when some item needs it.
public struct UninstallPreflight: Sendable {
    public enum Route: Sendable, Equatable {
        case direct
        /// Root-owned; the helper is connected and will move it.
        case helper
        /// Root-owned, and the helper isn't connected: not attempted.
        case needsHelper
        case blocked(String)

        public var canMove: Bool { self == .direct || self == .helper }
    }

    public struct Item: Sendable, Identifiable, Equatable {
        public var id: String { request.url.path }
        public let request: TrashRequest
        public let route: Route

        public init(request: TrashRequest, route: Route) {
            self.request = request
            self.route = route
        }
    }

    public struct App: Sendable, Identifiable {
        public var id: String { plan.id }
        public let plan: UninstallPlan
        public let bundle: Item
        /// Components, with nested ones folded into their parents.
        public let files: [Item]

        public init(plan: UninstallPlan, bundle: Item, files: [Item]) {
            self.plan = plan
            self.bundle = bundle
            self.files = files
        }

        /// The bundle can move; its files follow it (and stay if it doesn't).
        public var canStart: Bool { bundle.route.canMove }
        public var needsHelper: Bool { bundle.route == .needsHelper }
        public var blockedReason: String? { if case .blocked(let reason) = bundle.route { reason } else { nil } }
        public var items: [Item] { [bundle] + files }
        /// Items that will be attempted if the uninstall starts.
        public var movableItems: [Item] { canStart ? items.filter(\.route.canMove) : [] }
    }

    /// Whether the helper is part of this uninstall.
    public enum HelperUse: Sendable, Equatable {
        case notNeeded
        case ready
        /// Some item needs it, and it isn't connected (off, not installed, not responding, needs reinstall).
        case unavailable(String)
    }

    public let apps: [App]
    public let helper: HelperUse

    /// Moving still goes through `TrashService.moveToTrash` item by item, whatever routes a pre-flight carries.
    public init(apps: [App], helper: HelperUse) {
        self.apps = apps
        self.helper = helper
    }

    public var startable: [App] { apps.filter(\.canStart) }
    public var waitingForHelper: [App] { apps.filter(\.needsHelper) }
    public var blocked: [App] { apps.filter { $0.blockedReason != nil } }
    /// Root-owned files of apps that can start, which stay because the helper isn't connected.
    public var filesWaitingForHelper: [Item] { startable.flatMap(\.files).filter { $0.route == .needsHelper } }
    public var totalItems: Int { apps.reduce(0) { $0 + $1.items.count } }
    public var movableItemCount: Int { apps.reduce(0) { $0 + $1.movableItems.count } }
    public var movableBytes: Int64 {
        startable.reduce(0) { total, app in
            let files = app.plan.components.filter { component in
                app.files.contains { $0.request.url == component.url && $0.route.canMove }
            }
            return total + app.plan.app.allocatedSize + files.reduce(0) { $0 + $1.allocatedSize }
        }
    }

    public static let helperOff = "HouseKeeper's helper is off. Install it in Settings › General to move items your account can't."

    /// Classifies every item; asks the helper for its status (bounded, cached briefly) only if something needs it.
    public static func check(_ plans: [UninstallPlan], trash: TrashService) -> UninstallPreflight {
        let routed = plans.map { plan in
            let bundle = TrashRequest(url: plan.app.url, allowedRoot: plan.app.allowedRoot)
            let files = TrashService.removingNested(Array(plan.requests.dropFirst()))
            let route = { (request: TrashRequest) in trash.route(for: request.url, within: request.allowedRoot, module: .applications) }
            return (plan, (bundle, route(bundle)), files.map { ($0, route($0)) })
        }
        let needed = routed.contains { $0.1.1 == .helper || $0.2.contains { $0.1 == .helper } }
        let helper: HelperUse
        if !needed {
            helper = .notNeeded
        } else if let route = trash.helper.current {
            let health = route.health()
            helper = health.isConnected ? .ready : .unavailable(health.message)
        } else {
            helper = .unavailable(helperOff)
        }
        func item(_ pair: (TrashRequest, TrashRoute)) -> Item {
            let route: Route = switch pair.1 {
            case .direct: .direct
            case .helper: helper == .ready ? .helper : .needsHelper
            case .blocked(let reason): .blocked(reason)
            }
            return Item(request: pair.0, route: route)
        }
        return UninstallPreflight(apps: routed.map { App(plan: $0.0, bundle: item($0.1), files: $0.2.map(item)) },
                                  helper: helper)
    }
}
