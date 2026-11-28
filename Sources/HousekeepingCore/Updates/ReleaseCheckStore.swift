import Foundation

/// What the last successful check found, so an announced release is still shown after a relaunch
/// (automatic checks run at most daily). The check time itself lives in `AppSettings.lastUpdateCheck`.
public struct ReleaseCheckRecord: Codable, Equatable, Sendable {
    public var checkedAt: Date
    public var latest: ReleaseInfo

    public init(checkedAt: Date, latest: ReleaseInfo) {
        self.checkedAt = checkedAt
        self.latest = latest
    }
}

/// `update-check.json` in the app's data folder (re-based under HK_ROOT in development). The file is read on first
/// use or `preload()`, not when the store is created at launch (M26).
public final class ReleaseCheckStore: @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL
    /// `.some(nil)` once the file has been read and held no record; nil until it has been read.
    private var loaded: ReleaseCheckRecord??
    private var error: String?
    private var readBlocked = false

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// A read or write problem. Doesn't read the file itself.
    public var lastError: String? { lock.withLock { error } }

    /// Reads the file now (any thread).
    public func preload() { lock.withLock { _ = recordLoadingIfNeeded() } }

    public convenience init(roots: Roots) {
        self.init(fileURL: roots.appData.appendingPathComponent("update-check.json"))
    }

    public var record: ReleaseCheckRecord? { lock.withLock { recordLoadingIfNeeded() } }

    public func save(_ record: ReleaseCheckRecord) {
        lock.withLock {
            if loaded == nil { _ = recordLoadingIfNeeded() }
            loaded = .some(record)
            guard !readBlocked else { return }
            do {
                try JSONFile.save(record, to: fileURL)
                error = nil
            } catch {
                self.error = "Couldn't save the update check: \(error.localizedDescription)"
                coreLog.error("update check save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Caller holds the lock. The first call decodes the file.
    private func recordLoadingIfNeeded() -> ReleaseCheckRecord? {
        if let loaded { return loaded }
        let result = JSONFile.load(ReleaseCheckRecord.self, from: fileURL)
        loaded = .some(result.value)
        readBlocked = result.unreadableOriginal
        if let problem = result.error { error = problem }
        return result.value
    }
}
