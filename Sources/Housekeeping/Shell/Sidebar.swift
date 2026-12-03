import HousekeepingCore
import SwiftUI

/// What a hover label points at while the navigation rail shows icons only.
enum SidebarTarget: Hashable {
    case home, utilities, module(ModuleID), history, settings, toggle, disk
}

/// Shared width constants referenced by `RootView` window-sizing calculations.
@MainActor enum Sidebar {
    static let collapsedWidth: CGFloat = OpticalNavRail.compactWidth
    static let expandedWidth: CGFloat = OpticalNavRail.expandedWidth
}
