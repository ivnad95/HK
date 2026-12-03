/// The main window displays one destination at a time. Only scanner destinations carry a module ID.
package enum ShellDestination: Hashable, Sendable {
    case home, utilities, module(ModuleID), history, settings

    /// The existing scanner modules and Recovery Centre, available without a Pro licence.
    package static let freeDestinations: [Self] =
        ModuleSection.allCases.flatMap(\.modules).map(Self.module) + [.history]
}

/// The last scanner selection survives a visit to Home or any other shell page.
package struct ShellNavigation {
    package private(set) var destination: ShellDestination = .home
    package private(set) var selectedModule: ModuleID = .cleanup

    package init() {}

    package mutating func navigate(to destination: ShellDestination) {
        if case let .module(module) = destination { selectedModule = module }
        self.destination = destination
    }
}
