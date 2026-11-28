import Foundation

/// Runs every enabled Smart Care part at the same time and combines what they found into one
/// review. Read-only: every part is a module scan, and nothing here acts on files.
public struct SmartCareOrchestrator: Sendable {
    public let parts: Set<SmartCarePart>
    public let ignore: [IgnoreRule]
    public let sources: SmartCareSources

    public init(parts: Set<SmartCarePart>, ignore: [IgnoreRule] = [], sources: SmartCareSources) {
        self.parts = parts
        self.ignore = ignore
        self.sources = sources
    }

    /// Enabled parts in display order.
    public var enabledParts: [SmartCarePart] { SmartCarePart.allCases.filter(parts.contains) }

    /// - Parameter onEvent: called from the parts' tasks as each one starts and finishes.
    public func scan(progress: ScanProgress = ScanProgress(),
                     onEvent: @escaping @Sendable (SmartCareEvent) -> Void = { _ in }) async -> SmartCareReport {
        let interval = BenchSignposts.begin("smartCare.scan")
        defer { BenchSignposts.end("smartCare.scan", interval) }
        let started = Date()
        let ignore = ignore
        let sources = sources
        let outputs = await withTaskGroup(of: (SmartCarePart, SmartCarePartResult, Double).self) { group in
            for part in enabledParts {
                let source = sources.source(for: part)
                let rules = SmartCareCombiner.rules(for: part, from: ignore)
                group.addTask {
                    onEvent(.started(part))
                    let clock = ContinuousClock.now
                    let output = await source(rules, progress)
                    let elapsed = ContinuousClock.now - clock
                    let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                    onEvent(.finished(SmartCarePartSummary(part: part, result: output, seconds: seconds)))
                    return (part, output, seconds)
                }
            }
            var collected: [SmartCarePart: (SmartCarePartResult, Double)] = [:]
            var emittedFirst = false
            for await (part, output, seconds) in group {
                if !emittedFirst {
                    emittedFirst = true
                    BenchSignposts.event("smartCare.firstResult")
                }
                collected[part] = (output, seconds)
            }
            return collected
        }
        let combined = SmartCareCombiner.combine(outputs.mapValues(\.0), ignore: ignore, startedAt: started,
                                                 finishedAt: Date(), cancelled: progress.isCancelled)
        let summaries = enabledParts.compactMap { part in
            outputs[part].map { SmartCarePartSummary(part: part, result: $0.0, seconds: $0.1) }
        }
        if combined.merged + combined.nested > 0 {
            coreLog.notice("smart care: folded \(combined.merged) repeated and \(combined.nested) nested items")
        }
        return SmartCareReport(result: combined.result, sets: combined.sets, summaries: summaries,
                               merged: combined.merged, nested: combined.nested)
    }
}
