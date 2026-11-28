import Foundation
import Testing
@testable import HousekeepingCore

/// M26 (launch leftovers after P24): `onboarding.json`, `notifications.json` and `update-check.json` are read on
/// first use (or `preload()`), not when their stores are created in `AppModel.init`; a corrupt file is reported
/// only once read.
@Suite("Onboarding, alert and update-check stores load lazily")
struct LaunchStoresLazyTests {
    @Test func onboardingIsReadOnFirstUse() throws {
        let fx = try Fixture(); defer { fx.remove() }
        OnboardingStore(roots: fx.roots).update { $0.fullDiskAccessReminderDismissed = true }
        let store = OnboardingStore(roots: fx.roots)
        #expect(store.lastError == nil)
        #expect(store.state.fullDiskAccessReminderDismissed)
        store.update { $0.fullDiskAccessReminderDismissed = false }
        #expect(!OnboardingStore(roots: fx.roots).state.fullDiskAccessReminderDismissed)
    }

    @Test func corruptOnboardingIsReportedOnceRead() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("onboarding.json")
        try fx.file(url.path.replacingOccurrences(of: fx.root.path, with: ""), contents: Data("{oops".utf8))
        let store = OnboardingStore(roots: fx.roots)
        #expect(store.lastError == nil) // nothing read yet
        store.preload()
        #expect(store.state == OnboardingState())
        #expect(store.lastError != nil)
    }

    @Test func alertTimesAreReadOnFirstUse() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        CompanionAlertStore(roots: fx.roots).update { $0.lastSent["trashTooLarge"] = when }
        let store = CompanionAlertStore(roots: fx.roots)
        #expect(store.lastError == nil)
        #expect(store.state.lastSent["trashTooLarge"] == when)
        store.preload()
        #expect(store.state.lastSent["trashTooLarge"] == when)
    }

    @Test func corruptAlertFileIsReportedOnceRead() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("notifications.json")
        try fx.file(url.path.replacingOccurrences(of: fx.root.path, with: ""), contents: Data("[nope".utf8))
        let store = CompanionAlertStore(roots: fx.roots)
        #expect(store.lastError == nil)
        #expect(store.state.lastSent.isEmpty)
        #expect(store.lastError != nil)
    }

    @Test func updateCheckRecordIsReadOnFirstUse() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let release = ReleaseInfo(version: "0.2.0", build: "60", minimumSystem: "14.0",
                                  published: Date(timeIntervalSince1970: 1_800_000_000), notes: "Notes",
                                  downloadURL: URL(string: "https://example.org/hk.dmg")!)
        let record = ReleaseCheckRecord(checkedAt: Date(timeIntervalSince1970: 1_800_000_100), latest: release)
        ReleaseCheckStore(roots: fx.roots).save(record)
        let store = ReleaseCheckStore(roots: fx.roots)
        #expect(store.lastError == nil)
        #expect(store.record == record)
        store.preload()
        #expect(store.record == record)
        #expect(ReleaseCheckStore(roots: fx.roots).record == record)
    }

    @Test func corruptUpdateCheckIsReportedOnceRead() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("update-check.json")
        try fx.file(url.path.replacingOccurrences(of: fx.root.path, with: ""), contents: Data("{oops".utf8))
        let store = ReleaseCheckStore(roots: fx.roots)
        #expect(store.lastError == nil)
        store.preload()
        #expect(store.record == nil)
        #expect(store.lastError?.contains("update-check.json") == true)
    }
}
