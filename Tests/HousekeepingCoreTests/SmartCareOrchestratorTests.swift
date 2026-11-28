import Foundation
import Testing
@testable import HousekeepingCore

/// Every part waits here until all expected parts have arrived. Run one after another, the first
/// part would wait out the timeout alone, so "everyone arrived" proves they ran at the same time.
final class Rendezvous: @unchecked Sendable {
    private let lock = NSLock()
    private var arrived = 0
    private var allMet = true
    let expected: Int
    init(expected: Int) { self.expected = expected }

    func arrive(timeout: Duration = .seconds(10)) async {
        lock.withLock { arrived += 1 }
        let deadline = ContinuousClock.now + timeout
        while lock.withLock({ arrived }) < expected {
            if ContinuousClock.now > deadline { lock.withLock { allMet = false }; return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    var everyoneMet: Bool { lock.withLock { allMet && arrived == expected } }
}

final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [SmartCareEvent] = []
    func add(_ event: SmartCareEvent) { lock.withLock { recorded.append(event) } }
    var events: [SmartCareEvent] { lock.withLock { recorded } }
}

@Suite("SmartCareOrchestrator")
struct SmartCareOrchestratorTests {
    @Test func enabledPartsRunConcurrently() async {
        let meeting = Rendezvous(expected: SmartCarePart.allCases.count)
        let source: SmartCareSources.Source = { _, _ in
            await meeting.arrive()
            return SmartCarePartResult()
        }
        let sources = SmartCareSources(cleanup: source, duplicates: source, leftovers: source, privacy: source, startup: source)
        let report = await SmartCareOrchestrator(parts: Set(SmartCarePart.allCases), sources: sources).scan()
        #expect(meeting.everyoneMet)
        #expect(report.summaries.map(\.part) == SmartCarePart.allCases)
    }

    @Test func disabledPartsAreSkipped() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try fixture.dir("~/Library/Caches")
        let calls = CallLog()
        let everything = Dictionary(uniqueKeysWithValues: SmartCarePart.allCases.map { part in
            (part, SmartCarePartResult(categories: [SmartCareTest.category("c", [
                SmartCareTest.item(root.appendingPathComponent(part.rawValue), root: root)])],
                privacy: PrivacyInsight(), startup: StartupInsight()))
        })
        let report = await SmartCareOrchestrator(parts: [.cleanup, .privacy],
                                                 sources: SmartCareTest.stubs(everything, calls: calls)).scan()
        #expect(calls.parts == [.cleanup, .privacy])
        #expect(report.summaries.map(\.part) == [.cleanup, .privacy])
        #expect(report.result.allItems.map(\.url.lastPathComponent) == ["cleanup"])
        #expect(report.startup == nil)

        let none = await SmartCareOrchestrator(parts: [], sources: SmartCareTest.stubs(everything, calls: CallLog())).scan()
        #expect(none.summaries.isEmpty && none.result.categories.isEmpty)
    }

    @Test func aMissingPermissionIsANeedNotAFailure() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let downloads = try fixture.dir("~/Downloads")
        let results: [SmartCarePart: SmartCarePartResult] = [
            .cleanup: SmartCarePartResult(categories: [SmartCareTest.category("mail", [], need: .fullDiskAccess)],
                                          needsFullDiskAccess: true),
            .leftovers: SmartCarePartResult(categories: [SmartCareTest.category("installers", [
                SmartCareTest.item(downloads.appendingPathComponent("a.dmg"), root: downloads, size: 500)])]),
            .privacy: SmartCarePartResult(privacy: PrivacyInsight(), needsFullDiskAccess: true),
        ]
        let events = EventLog()
        let report = await SmartCareOrchestrator(parts: [.cleanup, .leftovers, .privacy],
                                                 sources: SmartCareTest.stubs(results)).scan { events.add($0) }
        #expect(report.partsNeedingAccess == [.cleanup, .privacy])
        #expect(report.result.totalSize == 500)
        #expect(report.result.categories.first { $0.id == "cleanup.mail" }?.needsPermission == .fullDiskAccess)
        let finished = events.events.compactMap { event -> SmartCarePart? in
            if case .finished(let summary) = event { return summary.part }
            return nil
        }
        #expect(Set(finished) == [.cleanup, .leftovers, .privacy])
    }

    @Test func eachPartStartsThenFinishes() async {
        let events = EventLog()
        _ = await SmartCareOrchestrator(parts: Set(SmartCarePart.allCases), sources: SmartCareTest.stubs()).scan {
            events.add($0)
        }
        for part in SmartCarePart.allCases {
            let started = events.events.firstIndex(of: .started(part))
            let finished = events.events.firstIndex { if case .finished(let s) = $0 { s.part == part } else { false } }
            #expect(started != nil && finished != nil && started! < finished!)
        }
    }

    @Test func eachPartGetsItsModulesIgnoreRules() async {
        let rules = [IgnoreRule(module: .myClutter, target: .pathPrefix("/x/Movies")),
                     IgnoreRule(module: .smartCare, target: .itemID("com.example.app")),
                     IgnoreRule(module: .spaceLens, target: .pathPrefix("/y"))]
        let calls = CallLog()
        _ = await SmartCareOrchestrator(parts: Set(SmartCarePart.allCases), ignore: rules,
                                        sources: SmartCareTest.stubs(calls: calls)).scan()
        #expect(calls.rules(.duplicates) == [rules[0], IgnoreRule(module: .myClutter, target: .itemID("com.example.app"))])
        #expect(calls.rules(.privacy) == [IgnoreRule(module: .protection, target: .itemID("com.example.app"))])
        for part in SmartCarePart.allCases {
            #expect(calls.rules(part).allSatisfy { $0.module == part.module })
        }
    }

    @Test func aStoppedScanIsMarkedCancelled() async {
        let progress = ScanProgress()
        progress.cancel()
        let report = await SmartCareOrchestrator(parts: [.cleanup], sources: SmartCareTest.stubs()).scan(progress: progress)
        #expect(report.result.wasCancelled)
    }

    @Test func insightsAreCounted() {
        let trace = { (id: String, kinds: [TraceKind], count: Int?, removable: Bool) in
            PrivacyTrace(id: id, browser: .chrome, kinds: kinds, title: id,
                         files: [TrashRequest(url: URL(fileURLWithPath: "/p/\(id)"), allowedRoot: URL(fileURLWithPath: "/p"))],
                         bytes: 100, itemCount: count, countText: "", note: nil, removable: removable)
        }
        let chrome = BrowserReport(browser: .chrome, profile: nil, traces: [
            trace("history", [.history], 40, true), trace("cookies", [.cookies], 12, true),
            trace("empty", [.autofill], 0, true), trace("passwords", [.passwords], 3, false)])
        let safari = BrowserReport(browser: .safari, profile: nil, traces: [], needsFullDiskAccess: true)
        let privacy = PrivacyInsight([safari, chrome])
        #expect(privacy.traces == 2 && privacy.items == 52 && privacy.bytes == 200)
        #expect(privacy.browsers == ["Google Chrome"] && privacy.locked == ["Safari"])
    }
}

extension SmartCareOrchestratorTests {
    private func launchItem(_ label: String, owner: String?, exists: Bool, signing: SigningVerdict,
                            appleName: Bool = false) -> LaunchItem {
        LaunchItem(plistURL: URL(fileURLWithPath: "/L/\(label).plist"), allowedRoot: URL(fileURLWithPath: "/L"),
                   kind: .userAgent, label: label, target: .binary("/opt/\(label)"), targetExists: exists,
                   signing: signing, runAtLoad: true, keepAlive: false, isDisabled: false, isLoaded: false, pid: nil,
                   ownerName: owner, problem: nil, usesAppleStyleName: appleName, canRemove: true)
    }

    @Test func startupItemsNeedingALookAreCountedOnce() {
        var report = LaunchItemsReport()
        report.items = [
            launchItem("com.ink.sync", owner: "Inkwell", exists: true, signing: .unsigned),
            launchItem("com.ink.helper", owner: "Inkwell", exists: false, signing: .missing),
            launchItem("com.apple.fake", owner: nil, exists: true, signing: .developer(teamID: "T", name: "X"), appleName: true),
            launchItem("com.good.agent", owner: "Good", exists: true, signing: .developer(teamID: "G", name: "Good")),
        ]
        let insight = StartupInsight(report)
        #expect(insight.total == 4 && insight.flagged == 2 && insight.broken == 1 && insight.attention == 3)
        #expect(insight.names == ["Inkwell", "com.apple.fake"]) // each app once, at most three
    }
}
