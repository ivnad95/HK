import Darwin
import Foundation

/// One item Housekeeper moved to the Trash: where it was and where it went.
public struct LedgerEntry: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let batch: UUID
    public let date: Date
    public let module: ModuleID
    public let original: String
    public let trashed: String
    public let allowedRoot: String
    public let bytes: Int64
    /// Moved by Housekeeper's privileged helper (Undo goes through the helper too). Optional, so ledgers written
    /// before the helper existed still decode (missing = false).
    public var privileged: Bool? = nil
    /// Device, inode, and volume UUID of the trashed item, so Undo refuses to restore a swapped file while surviving APFS/HFS+ remounts.
    public var device: UInt64? = nil
    public var inode: UInt64? = nil
    public var volumeUUID: String? = nil
}

/// Persistent record of trashed items, used for Undo. Entries whose trashed copy is gone
/// (the Trash was emptied) are pruned when the ledger is first read.
///
/// M26: the file is decoded (and each entry `lstat`ed) on first use, not when the ledger is created at launch;
/// `preload()` does it early from a background thread. Every reader sees the same pruned list as before.
public final class TrashLedger: @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL
    /// Nil until the file has been read (see `loadIfNeeded`).
    private var loaded: [LedgerEntry]?
    private var error: String?
    /// True when an existing ledger file failed to read (not corrupt-moved-aside), so writes won't clobber it.
    private var readBlocked = false

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Set when the ledger file couldn't be read or written; shown in the UI. Doesn't read the file itself (the
    /// root view asks at first paint), so a read problem shows once something has used the ledger or `preload()` ran.
    public var lastError: String? { lock.withLock { error } }

    /// Reads the file now (any thread). The launch path calls this after first paint.
    public func preload() { lock.withLock { _ = entriesLoadingIfNeeded() } }

    public var all: [LedgerEntry] { lock.withLock { entriesLoadingIfNeeded() } }

    public func entries(inBatch batch: UUID) -> [LedgerEntry] {
        lock.withLock { entriesLoadingIfNeeded().filter { $0.batch == batch } }
    }

    /// Verifies the ledger is readable (retrying if a prior read failed) and writable before moving items.
    public func prepareForMove() -> String? {
        lock.withLock {
            var current = entriesLoadingIfNeeded()
            if readBlocked, current.isEmpty {
                loaded = nil
                current = entriesLoadingIfNeeded()
            }
            if readBlocked {
                return error ?? "Couldn't read \(fileURL.lastPathComponent)."
            }
            if let problem = JSONFile.preflightWrite(to: fileURL) {
                let message = "Couldn't save the Undo ledger: \(problem)"
                error = message
                coreLog.error("ledger preflight failed: \(problem, privacy: .public)")
                return message
            }
            error = nil
            return nil
        }
    }

    @discardableResult
    func append(_ entry: LedgerEntry) -> String? {
        lock.withLock {
            loaded = entriesLoadingIfNeeded() + [entry]
            return persist()
        }
    }

    func remove(_ ids: Set<UUID>) {
        lock.withLock {
            loaded = entriesLoadingIfNeeded().filter { !ids.contains($0.id) }
            _ = persist()
        }
    }

    /// Caller holds the lock. The first call decodes the file and drops entries whose trashed copy is definitely gone.
    private func entriesLoadingIfNeeded() -> [LedgerEntry] {
        if let loaded { return loaded }
        let result = JSONFile.load([LedgerEntry].self, from: fileURL)
        let entries = (result.value ?? []).filter {
            let err = PathUtils.lstatError($0.trashed)
            return err != ENOENT && err != ENOTDIR
        }
        loaded = entries
        readBlocked = result.unreadableOriginal
        error = result.error
        return entries
    }

    /// Caller holds the lock. A write failure keeps the in-memory ledger (Undo still works
    /// this session) and is surfaced through `lastError`.
    @discardableResult
    private func persist() -> String? {
        guard !readBlocked else {
            return error ?? "Couldn't read \(fileURL.lastPathComponent)."
        }
        do {
            try JSONFile.save(loaded ?? [], to: fileURL)
            error = nil
            return nil
        } catch {
            let message = "Couldn't save the Undo ledger: \(error.localizedDescription)"
            self.error = message
            coreLog.error("ledger save failed: \(error.localizedDescription, privacy: .public)")
            return message
        }
    }
}
