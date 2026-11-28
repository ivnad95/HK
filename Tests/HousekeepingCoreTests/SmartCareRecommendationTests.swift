import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Smart Care recommendations")
struct SmartCareRecommendationTests {
    private func summary(_ part: SmartCarePart, access: Bool = false,
                         startup: StartupInsight? = nil, privacy: PrivacyInsight? = nil) -> SmartCarePartSummary {
        SmartCarePartSummary(part: part, result: SmartCarePartResult(privacy: privacy, startup: startup,
                                                                   needsFullDiskAccess: access), seconds: 0)
    }

    private func result(_ bytes: [SmartCarePart: Int64] = [:], canTrash: Bool = true) -> ModuleResult {
        let outputs = Dictionary(uniqueKeysWithValues: bytes.map { part, size in
            (part, SmartCarePartResult(categories: [SmartCareTest.category("test", [
                SmartCareTest.item(URL(fileURLWithPath: "/tmp/recommendation-\(part.rawValue)"),
                                   root: URL(fileURLWithPath: "/tmp"), size: size, canTrash: canTrash)
            ])]))
        })
        return SmartCareTest.combine(outputs).result
    }

    @Test func largestRemainingOpportunityUsesCombinedResult() {
        let current = result([.cleanup: 100, .duplicates: 300])
        #expect(SmartCareRecommendation.next(result: current, summaries: []) == .review(.duplicates, bytes: 300))
        #expect(SmartCareRecommendation.next(result: result([.cleanup: 100]), summaries: []) == .review(.cleanup, bytes: 100))
    }

    @Test func startupAttentionTakesPriorityWithoutClaimingMalware() {
        var insight = StartupInsight()
        insight.attention = 2
        #expect(SmartCareRecommendation.next(result: result([.cleanup: 100]),
                                             summaries: [summary(.startup, startup: insight)]) == .startup(items: 2))
    }

    @Test func listOnlyItemsAreNeverRecommendedForRemoval() {
        #expect(SmartCareRecommendation.next(result: result([.cleanup: 100], canTrash: false), summaries: []) == nil)
    }

    @Test func blockedChecksAreNotReportedAsClean() {
        #expect(SmartCareRecommendation.next(result: result(), summaries: [summary(.cleanup, access: true)]) == .access)
    }

    @Test func privacyIsOptionalAndAccessComesFirst() {
        var privacy = PrivacyInsight()
        privacy.traces = 3
        let summaries = [summary(.privacy, privacy: privacy)]
        #expect(SmartCareRecommendation.next(result: result(), summaries: summaries) == .privacy(traces: 3))
        #expect(SmartCareRecommendation.next(result: result(), summaries: summaries + [summary(.cleanup, access: true)]) == .access)
    }

    @Test func cancelledAndPartialScansDoNotRecommendActions() {
        var current = result([.cleanup: 100])
        current.wasCancelled = true
        #expect(SmartCareRecommendation.next(result: current, summaries: []) == nil)
        current.wasCancelled = false
        current.categories[0].isMeasuring = true
        #expect(SmartCareRecommendation.next(result: current, summaries: []) == nil)
    }

    @Test func emptyResultHasNoInventedRecommendation() {
        #expect(SmartCareRecommendation.next(result: result(), summaries: []) == nil)
    }

    @Test func equalBenefitsHaveAStableOrder() {
        #expect(SmartCareRecommendation.next(result: result([.cleanup: 100, .duplicates: 100]),
                                             summaries: []) == .review(.cleanup, bytes: 100))
    }
}
