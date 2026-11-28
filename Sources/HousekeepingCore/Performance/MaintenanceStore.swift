import Foundation

/// "Last run" dates of the maintenance tasks, as JSON in the app data folder
/// (`maintenance.json`, re-based under HK_ROOT in development). Kept apart from AppSettings.
public final class MaintenanceStore: @unchecked Sendable {
    private struct Stored: Codable {
        var lastRun: [String: Date] = [:]
    }

    private let lock = NSLock()
    private let fileURL: URL
    /// Nil until the file has been read (M26: on first use, not at launch; `preload()` reads it early).
    private var loaded: Stored?
    private var error: String?
    private var readBlocked = false

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public convenience init(roots: Roots) {
        self.init(fileURL: roots.appData.appendingPathComponent("maintenance.json"))
    }

    /// A read or write problem. Doesn't read the file itself.
    public var lastError: String? { lock.withLock { error } }

    /// Reads the file now (any thread).
    public func preload() { lock.withLock { _ = storedLoadingIfNeeded() } }

    public func lastRun(_ task: MaintenanceTaskID) -> Date? {
        lock.withLock { storedLoadingIfNeeded().lastRun[task.rawValue] }
    }

    public func recordRun(_ task: MaintenanceTaskID, at date: Date = Date()) {
        lock.withLock {
            var stored = storedLoadingIfNeeded()
            stored.lastRun[task.rawValue] = date
            loaded = stored
            guard !readBlocked else { return }
            do {
                try JSONFile.save(stored, to: fileURL)
                error = nil
            } catch {
                self.error = "Couldn't save maintenance dates: \(error.localizedDescription)"
                coreLog.error("maintenance store save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Caller holds the lock. The first call decodes the file.
    private func storedLoadingIfNeeded() -> Stored {
        if let loaded { return loaded }
        let result = JSONFile.load(Stored.self, from: fileURL)
        let stored = result.value ?? Stored()
        loaded = stored
        readBlocked = result.unreadableOriginal
        if let problem = result.error { error = problem }
        return stored
    }
}
