import Foundation
import Testing
@testable import HousekeepingCore

struct ProDiscoveryTests {
    @Test func aPreviousOnboardingFileDoesNotLoseItsAccessPreference() throws {
        let data = Data(#"{"fullDiskAccessReminderDismissed":true}"#.utf8)
        var state = try JSONDecoder().decode(OnboardingState.self, from: data)
        #expect(state.fullDiskAccessReminderDismissed)
        #expect(state.proDiscovery == nil)
        state.recordFirstScanForProDiscovery()
        #expect(state.proDiscovery == .available)
        #expect(state.fullDiskAccessReminderDismissed)
    }

    @Test func dismissingTheSuggestionSurvivesRelaunchAndFurtherScans() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = OnboardingStore(roots: fixture.roots)
        store.update { $0.recordFirstScanForProDiscovery() }
        #expect(OnboardingStore(roots: fixture.roots).state.proDiscovery == .available)
        store.update { $0.dismissProDiscovery() }

        let reopened = OnboardingStore(roots: fixture.roots)
        reopened.update { $0.recordFirstScanForProDiscovery() }
        #expect(reopened.state.proDiscovery == .dismissed)
        #expect(reopened.lastError == nil)
    }
}
