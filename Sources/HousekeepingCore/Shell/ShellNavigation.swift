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
    package private(set) var backStack: [ShellDestination] = []
    package var canGoBack: Bool { !backStack.isEmpty }

    package init() {}

    package mutating func navigate(to destination: ShellDestination) {
        if destination != self.destination { backStack.append(self.destination) }
        apply(destination)
    }

    package mutating func goBack() {
        guard let destination = backStack.popLast() else { return }
        apply(destination)
    }

    private mutating func apply(_ destination: ShellDestination) {
        if case let .module(module) = destination { selectedModule = module }
        self.destination = destination
    }
}
