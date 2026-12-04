import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Shell layout: navigation, sidebar sections and badge text")
struct ShellLayoutTests {
    static let destinations: [ShellDestination] = [.home, .utilities, .history, .settings]
        + ModuleID.allCases.map(ShellDestination.module)

    @Test(arguments: destinations)
    func routingAlwaysReplacesTheVisiblePage(destination: ShellDestination) {
        for prior in Self.destinations {
            var state = ShellNavigation()
            state.navigate(to: .module(.applications))
            state.navigate(to: prior)
            let priorModule = state.selectedModule
            state.navigate(to: destination)
            #expect(state.destination == destination)

            if case let .module(module) = destination {
                #expect(state.selectedModule == module)
            } else {
                #expect(state.selectedModule == priorModule)
            }
        }
    }

    @Test func navigationHistoryReturnsAcrossShellAndModules() {
        var state = ShellNavigation()
        #expect(!state.canGoBack)
        state.navigate(to: .module(.cleanup))
        state.navigate(to: .settings)
        state.navigate(to: .module(.spaceLens))
        state.navigate(to: .module(.spaceLens)) // re-selecting the visible destination is not another history step
        #expect(state.canGoBack)
        state.goBack()
        #expect(state.destination == .settings)
        state.goBack()
        #expect(state.destination == .module(.cleanup))
        state.goBack()
        #expect(state.destination == .home)
        state.goBack() // at the start: a no-op, not an invented destination
        #expect(state.destination == .home)
        #expect(!state.canGoBack)
    }

    @Test func freeDestinationsIncludeAllScannerModulesAndRecoveryCentre() {
        let free = ShellDestination.freeDestinations
        #expect(free.count == 8)
        #expect(Set(free) == Set(ModuleID.allCases.map(ShellDestination.module) + [.history]))
    }

    @Test func everyModuleIsListedExactlyOnce() {
        let listed = ModuleSection.allCases.flatMap(\.modules)
        #expect(listed.count == ModuleID.allCases.count)
        #expect(Set(listed) == Set(ModuleID.allCases))
    }

    @Test func sectionsAndOrderMatchTheDesign() {
        #expect(ModuleSection.allCases.map(\.title) == ["Overview", "Clean", "Optimize", "Protect"])
        #expect(ModuleSection.overview.modules == [.smartCare])
        #expect(ModuleSection.clean.modules == [.cleanup, .myClutter, .spaceLens])
        #expect(ModuleSection.optimize.modules == [.performance, .applications])
        #expect(ModuleSection.protect.modules == [.protection])
    }

    @Test(arguments: ModuleID.allCases)
    func sectionLookupAgreesWithTheLists(module: ModuleID) {
        #expect(ModuleSection.of(module).modules.contains(module))
    }

    @Test(arguments: [
        (Int64(1), "1 byte"), (512, "512 bytes"), (999, "999 bytes"),
        (1_000, "1 KB"), (1_500, "2 KB"), (98_000, "98 KB"), (7_300_000, "7.3 MB"), (21_000_000, "21 MB"),
        (450_500_000, "450.5 MB"), (896_200_000, "896.2 MB"), (2_130_000_000, "2.13 GB"), (15_300_000_000, "15.3 GB"),
        (76_400_000_000, "76.4 GB"), (494_400_000_000, "494.4 GB"), (999_700, "1 MB"), (99_950_000, "100 MB"),
        (999_950_000, "1 GB"), (9_960_000, "10 MB"), (1_500_000_000_000, "1.5 TB"), (1_250_000_000_000, "1.25 TB"),
    ])
    func compactBytes(value: Int64, expected: String) {
        #expect(BadgeText.bytes(value, locale: Locale(identifier: "en_US")) == expected)
    }

    /// M26 D10: the sidebar badge ("896.2 MB") and the page title ("896.2 MB found", `ByteCountFormatter`'s file
    /// style) must never disagree, so the badge is checked against the formatter itself over a spread of sizes.
    @Test func roundsLikeTheFileStyleFormatter() {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        var value: Int64 = 1
        while value < 5_000_000_000_000 {
            for sample in [value, value * 3 + 7, value * 9 + 950] {
                #expect(BadgeText.bytes(sample, locale: .current) == formatter.string(fromByteCount: sample),
                        "\(sample) bytes")
            }
            value *= 10
        }
    }

    @Test func nothingToShowForZeroOrNegative() {
        #expect(BadgeText.bytes(0) == nil)
        #expect(BadgeText.bytes(-5) == nil)
        #expect(BadgeText.count(0) == nil)
        #expect(BadgeText.count(-1) == nil)
    }

    @Test func usesTheLocaleDecimalSeparator() {
        #expect(BadgeText.bytes(2_130_000_000, locale: Locale(identifier: "de_DE")) == "2,13 GB")
    }

    @Test func counts() {
        #expect(BadgeText.count(3) == "3")
        #expect(BadgeText.count(999) == "999")
        #expect(BadgeText.count(1_000) == "999+")
    }
}
