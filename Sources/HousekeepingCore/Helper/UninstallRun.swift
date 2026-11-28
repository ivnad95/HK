import Foundation

/// Asks a running uninstall to stop after the item it is moving.
public final class UninstallStop: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    public init() {}
    public var isStopped: Bool { lock.withLock { stopped } }
    public func stop() { lock.withLock { stopped = true } }
}

/// One item of an uninstall, after it was handled.
public struct UninstallItemResult: Sendable, Identifiable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case moved(Int64)
        case failed(String)
        /// Not attempted (needs the helper, blocked, its app stayed, or the uninstall was stopped).
        case skipped(String)
    }

    /// Position in the run.
    public let id: Int
    public let path: String
    public let appName: String
    public let isBundle: Bool
    public let outcome: Outcome
}

public enum UninstallEvent: Sendable {
    case starting(index: Int, total: Int, path: String, appName: String)
    case finished(UninstallItemResult)
}

public struct UninstallReport: Sendable {
    /// Moved items (one batch, one Undo) and the items that were tried and failed.
    public let outcome: UninstallOutcome
    public let items: [UninstallItemResult]
    public let wasStopped: Bool

    public var moved: [UninstallItemResult] { items.filter { if case .moved = $0.outcome { true } else { false } } }
    public var failed: [TrashFailure] {
        items.compactMap { if case .failed(let reason) = $0.outcome { TrashFailure(path: $0.path, reason: reason) } else { nil } }
    }
    public var skipped: [TrashFailure] {
        items.compactMap { if case .skipped(let reason) = $0.outcome { TrashFailure(path: $0.path, reason: reason) } else { nil } }
    }
}

extension TrashService {
    public static let stoppedReason = "Not moved: you stopped the uninstall."

    /// Runs a pre-flight's plan: each app's bundle first, then its files (which stay if the bundle didn't move). Items the
    /// pre-flight marked as needing the helper or blocked are skipped without being tried. `stop` is checked before each
    /// item, so a stop takes effect after the current one; everything moved so far is in the ledger under one batch, so
    /// Undo puts exactly that back. The caller must have quit the apps it starts.
    public func uninstall(_ check: UninstallPreflight, stop: UninstallStop? = nil,
                          onEvent: (@Sendable (UninstallEvent) -> Void)? = nil) -> UninstallReport {
        let batch = UUID()
        let total = check.totalItems
        var moved: [LedgerEntry] = []
        var results: [UninstallItemResult] = []
        for app in check.apps {
            let name = app.plan.app.name
            var bundleMoved = false
            for item in app.items {
                let isBundle = item.request == app.bundle.request
                let index = results.count
                let outcome: UninstallItemResult.Outcome
                if stop?.isStopped == true {
                    outcome = .skipped(Self.stoppedReason)
                } else if !isBundle && !bundleMoved {
                    outcome = .skipped("Left in place because \(name) itself wasn't moved.")
                } else {
                    switch item.route {
                    case .blocked(let reason):
                        outcome = .skipped(reason)
                    case .needsHelper:
                        outcome = .skipped("Needs Housekeeper's helper, which isn't connected.")
                    case .helper where helper.current == nil:
                        // It stopped answering during this run (the app detaches it then): not retried as this account.
                        outcome = .skipped("Needs Housekeeper's helper, which stopped answering during the uninstall.")
                    case .direct, .helper:
                        onEvent?(.starting(index: index, total: total, path: item.request.url.path, appName: name))
                        do {
                            let entry = try moveToTrash(item.request.url, within: item.request.allowedRoot,
                                                        module: .applications, batch: batch)
                            moved.append(entry)
                            bundleMoved = bundleMoved || isBundle
                            outcome = .moved(entry.bytes)
                        } catch {
                            outcome = .failed(error.description)
                        }
                    }
                }
                let result = UninstallItemResult(id: index, path: item.request.url.path, appName: name,
                                                 isBundle: isBundle, outcome: outcome)
                results.append(result)
                onEvent?(.finished(result))
            }
        }
        let failures = results.compactMap { result -> TrashFailure? in
            if case .failed(let reason) = result.outcome { TrashFailure(path: result.path, reason: reason) } else { nil }
        }
        let outcome = UninstallOutcome(plans: check.apps.map(\.plan),
                                       trash: TrashOutcome(batch: batch, moved: moved, failures: failures))
        let stopped = results.contains { $0.outcome == .skipped(Self.stoppedReason) }
        return UninstallReport(outcome: outcome, items: results, wasStopped: stopped)
    }
}
