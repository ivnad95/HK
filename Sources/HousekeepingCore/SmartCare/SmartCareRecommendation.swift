import Foundation

/// A next step from the current combined result, never a command to change files.
public enum SmartCareRecommendation: Equatable, Sendable {
    case review(SmartCarePart, bytes: Int64)
    case startup(items: Int)
    case privacy(traces: Int)
    case access

    public static func next(result: ModuleResult, summaries: [SmartCarePartSummary]) -> Self? {
        guard !result.wasCancelled, !result.isPartial else { return nil }
        if let startup = summaries.first(where: { $0.part == .startup })?.startup, startup.attention > 0 {
            return .startup(items: startup.attention)
        }
        // Use the remaining, de-duplicated result: summary bytes still include items already cleaned.
        let candidates = SmartCarePart.allCases.filter(\.isRemovable).map { part in
            let bytes = result.categories.filter { $0.info.group.id == part.group.id }
                .flatMap(\.items).filter(\.canTrash).reduce(Int64(0)) { $0 + $1.allocatedSize }
            return (part, bytes)
        }
        if let largest = candidates.filter({ $0.1 > 0 }).max(by: {
            if $0.1 == $1.1 { return $0.0.rawValue > $1.0.rawValue }
            return $0.1 < $1.1
        }) {
            return .review(largest.0, bytes: largest.1)
        }
        if summaries.contains(where: \.needsFullDiskAccess) { return .access }
        if let privacy = summaries.first(where: { $0.part == .privacy })?.privacy, privacy.traces > 0 {
            return .privacy(traces: privacy.traces)
        }
        return nil
    }
}
