import Darwin
import Foundation

/// One move the helper made: the binding that lets it put the item back later, and only that item.
public struct HelperMoveRecord: Codable, Sendable, Equatable {
    public let uid: UInt32
    public let trashed: String
    public let original: String
    public let device: UInt64
    public let inode: UInt64
    public let date: Date
    public var volumeUUID: String? = nil
}

/// The helper's own record of its moves (root-owned, mode 0600). `restore` is refused for anything not in it, so the
/// helper can't be used to place an arbitrary file from a user's Trash into a system folder. Records whose item has
/// left the Trash (it was emptied or put back by hand) are dropped on load.
public final class HelperMoveStore: @unchecked Sendable {
    public static let defaultURL = URL(fileURLWithPath: "/Library/Application Support/app.housekeeping.helper/moves.json")
    static let maxRecords = 20_000

    private let lock = NSLock()
    private let fileURL: URL
    private var records: [HelperMoveRecord] = []
    private var readBlocked = false
    public private(set) var lastError: String?

    public init(fileURL: URL) {
        self.fileURL = fileURL
        load()
    }

    public var all: [HelperMoveRecord] { lock.withLock { records } }

    /// Verifies the move store is readable (retrying if a prior read failed) and writable before moving items.
    public func prepareForMove() -> String? {
        lock.withLock {
            if readBlocked, records.isEmpty {
                load()
            }
            if readBlocked {
                return lastError ?? "Couldn't read \(fileURL.lastPathComponent)."
            }
            if let problem = JSONFile.preflightWrite(to: fileURL) {
                let message = "Couldn't save the helper's move record: \(problem)"
                lastError = message
                helperLog.error("move record preflight failed: \(problem, privacy: .public)")
                return message
            }
            lastError = nil
            return nil
        }
    }

    @discardableResult
    func add(_ record: HelperMoveRecord) -> String? {
        lock.withLock {
            records.append(record)
            if records.count > Self.maxRecords { records.removeFirst(records.count - Self.maxRecords) }
            return persist()
        }
    }

    func find(uid: uid_t, trashed: String, original: String) -> HelperMoveRecord? {
        lock.withLock { records.last { $0.uid == uid && $0.trashed == trashed && $0.original == original } }
    }

    func remove(_ record: HelperMoveRecord) {
        lock.withLock {
            records.removeAll { $0 == record }
            _ = persist()
        }
    }

    /// Caller holds the lock (or `init`).
    private func load() {
        let loaded = JSONFile.load([HelperMoveRecord].self, from: fileURL)
        records = (loaded.value ?? []).filter {
            let err = PathUtils.lstatError($0.trashed)
            return err != ENOENT && err != ENOTDIR
        }
        lastError = loaded.error
        readBlocked = loaded.unreadableOriginal
    }

    /// Caller holds the lock.
    @discardableResult
    private func persist() -> String? {
        guard !readBlocked else {
            return lastError ?? "Couldn't read \(fileURL.lastPathComponent)."
        }
        do {
            try JSONFile.save(records, to: fileURL)
            chmod(fileURL.path, 0o600)
            lastError = nil
            return nil
        } catch {
            let message = "Couldn't save the helper's move record: \(error.localizedDescription)"
            lastError = message
            helperLog.error("move record save failed: \(error.localizedDescription, privacy: .public)")
            return message
        }
    }
}
