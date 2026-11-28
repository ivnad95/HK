import Foundation
import Testing
@testable import HousekeepingCore

/// M23 "Free up now": one plan built from the quick clean, the file cache and the idle apps. Pure; nothing runs here.
@Suite("Companion free up")
struct CompanionFreeUpTests {
    static func idle(_ pid: Int32, bytes: UInt64 = 500 << 20, unused: TimeInterval = 45 * 60) -> IdleApp {
        IdleApp(app: MemoryApp(pid: pid, bundleID: "app.\(pid)", name: "App \(pid)", footprint: bytes), unused: unused)
    }

    static let junk = FreeUpPlan.Junk(bytes: 2_100_000_000, count: 12, categories: ["Caches", "Logs"], needsAccess: false)
    static let cached: UInt64 = 14 << 30

    @Test func emptyInputsGiveNoAvailablePartAndNothingSelected() {
        let plan = FreeUpPlan(junk: nil, cachedMemory: nil, idleApps: [])
        #expect(plan.parts.map(\.kind) == [.junk, .memory, .idleApps]) // always in running order
        #expect(plan.parts.allSatisfy { !$0.isAvailable })
        #expect(plan.selected.isEmpty && plan.selectedParts.isEmpty)
        #expect(plan.summary == "Nothing to free right now")
        #expect(plan.parts[0].detail == "Not checked yet")
        #expect(FreeUpPlan(junk: nil, scanning: true, cachedMemory: nil, idleApps: []).parts[0].detail == "Looking…")
    }

    @Test func everyAvailablePartIsSelectedByDefault() {
        let plan = FreeUpPlan(junk: Self.junk, cachedMemory: Self.cached, idleApps: [Self.idle(1), Self.idle(2), Self.idle(3)])
        #expect(plan.parts.allSatisfy { $0.isAvailable })
        #expect(plan.selected == [.junk, .memory, .idleApps])
        #expect(plan.parts[0].detail == "2.1 GB of caches and logs")
        #expect(plan.parts[0].bytes == 2_100_000_000)
        #expect(plan.parts[1].detail == "14 GB cached")
        #expect(plan.parts[1].bytes == Int64(Self.cached))
        #expect(plan.parts[2].detail == "3 apps unused for 45m or more")
        #expect(plan.parts[2].bytes == nil)
    }

    @Test func needsAccessWithNothingFoundSaysWhy() {
        let locked = FreeUpPlan.Junk(bytes: 0, count: 0, categories: [], needsAccess: true)
        let plan = FreeUpPlan(junk: locked, cachedMemory: nil, idleApps: [])
        #expect(!plan.parts[0].isAvailable)
        #expect(plan.parts[0].detail == "Some places need Full Disk Access to check")
        // Junk that was found is still cleanable; the note stays.
        let partly = FreeUpPlan.Junk(bytes: 2_100_000_000, count: 3, categories: ["Caches"], needsAccess: true)
        let found = FreeUpPlan(junk: partly, cachedMemory: nil, idleApps: []).parts[0]
        #expect(found.isAvailable && found.detail == "2.1 GB of caches · more may need Full Disk Access")
    }

    @Test func smallCacheAndNoIdleAppsAreUnavailable() {
        let plan = FreeUpPlan(junk: FreeUpPlan.Junk(bytes: 0, count: 0, categories: [], needsAccess: false),
                              cachedMemory: MemoryRelief.noticeable - 1, idleApps: [])
        #expect(plan.parts.map(\.isAvailable) == [false, false, false])
        #expect(plan.parts.map(\.detail) == ["No safe junk found", "Little cached", "None idle"])
    }

    @Test func togglingSelectsOnlyAvailableParts() {
        var plan = FreeUpPlan(junk: Self.junk, cachedMemory: Self.cached, idleApps: [])
        plan.toggle(.junk)
        #expect(plan.selected == [.memory])
        plan.toggle(.junk)
        #expect(plan.selected == [.junk, .memory])
        plan.toggle(.idleApps) // unavailable: stays out
        #expect(plan.selected == [.junk, .memory])
        plan.selected = [.idleApps, .memory] // a stale selection can't bring an unavailable part back
        #expect(plan.selectedParts.map(\.kind) == [.memory])
    }

    @Test func summaryAddsUpWhatIsTicked() {
        var plan = FreeUpPlan(junk: Self.junk, cachedMemory: Self.cached, idleApps: [Self.idle(1), Self.idle(2), Self.idle(3)])
        #expect(plan.summary == "About 17.13 GB back · 3 apps quit")
        plan.toggle(.idleApps)
        #expect(plan.summary == "About 17.13 GB back")
        plan.toggle(.junk)
        plan.toggle(.memory)
        #expect(plan.summary == "Nothing ticked")
        let appsOnly = FreeUpPlan(junk: nil, cachedMemory: nil, idleApps: [Self.idle(1)])
        #expect(appsOnly.summary == "1 app quit")
    }
}
