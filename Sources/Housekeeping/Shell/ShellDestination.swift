import HousekeepingCore
import SwiftUI

extension ShellDestination {
    var title: String {
        switch self {
        case .home: "Home"
        case .utilities: "Utilities"
        case let .module(module): ModuleStyle.of(module).title
        case .history: "Recovery Centre"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .utilities: "square.grid.2x2"
        case let .module(module): ModuleStyle.of(module).symbol
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape"
        }
    }

    var backdropAccent: Color {
        switch self {
        case .home: ModuleStyle.of(.smartCare).accent
        case .utilities, .history: Palette.mint
        case .settings: Palette.pool
        case let .module(module): ModuleStyle.of(module).accent
        }
    }

    var backdropSeed: Int {
        let moduleCount = ModuleID.allCases.count
        switch self {
        case .home: return moduleCount
        case .utilities: return moduleCount + 1
        case .history: return moduleCount + 2
        case .settings: return moduleCount + 4
        case let .module(module): return ModuleID.allCases.firstIndex(of: module) ?? 0
        }
    }
}
