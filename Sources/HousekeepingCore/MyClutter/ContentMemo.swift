import CryptoKit
import Darwin
import Foundation

/// M19: what earlier scans learnt about files that haven't changed (image fingerprints, full SHA-256 digests), so
/// repeat My Clutter and Smart Care scans don't read them again.
///
/// - An entry counts only while the file is the same file, unchanged: same volume and inode, same size, and the same
///   modification *and* change times to the nanosecond. Apps can set mtime but not ctime, which moves on every write.
/// - Only on APFS and HFS+, where inode numbers are persistent and ctime is kept on its own. On exFAT, FAT, SMB and
///   other file systems inode numbers can be made up or reused, so files there are always read.
/// - A cached full digest is used only when this run's fresh head+tail digest matches the one stored with it.
/// - Scans only read the memo and add to it in memory. The app writes it afterwards (`save()`) into its own data folder,
///   never into a scanned place.
///
/// Ideas from fclones' hash cache (MIT, Piotr Kołaczkowski) and PureMac's file-identity key (MIT, PureMac
/// Contributors); the stricter key is ours. See THIRD_PARTY_NOTICES.md.
public final class ContentMemo: @unchecked Sendable {
    struct Stamp: Codable, Hashable {
        var size: Int64
        var modified: Int64 // ns
        var changed: Int64  // ns
    }

    struct Entry: Codable {
        var stamp: Stamp
        var partial: Data?
        var full: Data?
        /// M24b: the four image hashes (`ImageHasher.Fingerprint`); all or none.
        var image: UInt64?
        var mirrored: UInt64?
        var phash: UInt64?
        var phashMirrored: UInt64?
        var pixels: Int?
        var run: Int
    }

    /// A file's identity and stamp, read with one `lstat` before anything is read from it.
    struct Probe {
        let key: String
        let stamp: Stamp
    }

    private struct Stored: Codable {
        /// `ImageHasher.version` when written (absent before M24b); image answers from another version are dropped.
        var images: Int?
        var run: Int
        var entries: [String: Entry]
    }

    /// Entries kept on disk; the ones seen longest ago go first.
    static let limit = 150_000
    /// File systems whose inode numbers and change times the memo trusts (`statfs` type names).
    static let trustedFileSystems = PathUtils.trustedFileSystems

    public let fileURL: URL?
    private let lock = NSLock()
    /// Held for a whole save (snapshot, encode, write), so an older snapshot can never land after a newer one.
    private let saveLock = NSLock()
    private var entries: [String: Entry] = [:]
    private var run = 1
    private var dirty = false
    /// Volume UUID per device for the scans running now; nil for a volume the memo doesn't trust.
    private var volumes: [Int32: String?] = [:]
    /// Scans using the memo now (`beginScan`/`endScan`); the in-memory copy is let go only when none are.
    private var activeScans = 0

    private var loaded = false
    private var readBlocked = false

    /// `fileURL` is read on first use, on a scan thread, never during init. A corrupt file is moved aside (JSONFile)
    /// and the memo starts empty.
    public init(fileURL: URL?) {
        self.fileURL = fileURL
        loaded = fileURL == nil
    }

    /// Caller holds the lock.
    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let fileURL else { return }
        let result = JSONFile.load(Stored.self, from: fileURL)
        readBlocked = result.unreadableOriginal
        if let stored = result.value {
            entries = stored.images == ImageHasher.version ? stored.entries : stored.entries.mapValues(Self.withoutImage)
            run = stored.run + 1
        }
    }

    /// The entry with its image answers dropped (an older hash format); content digests carry over.
    private static func withoutImage(_ entry: Entry) -> Entry {
        Entry(stamp: entry.stamp, partial: entry.partial, full: entry.full, run: entry.run)
    }

    public convenience init(roots: Roots) {
        self.init(fileURL: roots.appData.appendingPathComponent("content-memo.json"))
    }

    var count: Int { lock.withLock { loadIfNeeded(); return entries.count } }

    /// M26 P5: reads the file now (if it isn't in memory yet) and returns the seconds it took, so a scan can decode it
    /// in parallel with its walk instead of inside the first hasher thread that asks. Safe to call at any time.
    @discardableResult
    public func preload() -> TimeInterval {
        let start = Date()
        lock.withLock { loadIfNeeded() }
        return Date().timeIntervalSince(start)
    }
    var isLoaded: Bool { lock.withLock { loaded } }
    var knownVolumes: Int { lock.withLock { volumes.count } }

    /// Call when a scan starts. Volumes are looked up afresh for each scan: after an eject, another drive can be
    /// given the same device number.
    public func beginScan() {
        lock.withLock {
            activeScans += 1
            volumes = [:]
        }
    }

    public func endScan() {
        lock.withLock { activeScans = max(0, activeScans - 1) }
    }

    func probe(_ path: String) -> Probe? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0, let volume = volume(of: info.st_dev, path: path) else { return nil }
        func ns(_ time: timespec) -> Int64 { Int64(time.tv_sec) * 1_000_000_000 + Int64(time.tv_nsec) }
        return Probe(key: "\(volume)/\(info.st_ino)",
                     stamp: Stamp(size: Int64(info.st_size), modified: ns(info.st_mtimespec), changed: ns(info.st_ctimespec)))
    }

    func image(_ probe: Probe) -> ImageHasher.Fingerprint? {
        lock.withLock {
            loadIfNeeded()
            guard let entry = entries[probe.key], entry.stamp == probe.stamp, let hash = entry.image,
                  let mirrored = entry.mirrored, let phash = entry.phash, let phashMirrored = entry.phashMirrored
            else { return nil }
            markUsed(probe.key, entry)
            return ImageHasher.Fingerprint(hash: hash, mirrored: mirrored, phash: phash, phashMirrored: phashMirrored,
                                           pixels: entry.pixels ?? 0)
        }
    }

    func remember(_ fingerprint: ImageHasher.Fingerprint, for probe: Probe) {
        update(probe) { entry in
            entry.image = fingerprint.hash
            entry.mirrored = fingerprint.mirrored
            entry.phash = fingerprint.phash
            entry.phashMirrored = fingerprint.phashMirrored
            entry.pixels = fingerprint.pixels
        }
    }

    /// The full digest's bytes, when the file is unchanged and this run's head+tail digest matches the stored one.
    func full(_ probe: Probe, partial: SHA256.Digest) -> Data? {
        lock.withLock {
            loadIfNeeded()
            guard let entry = entries[probe.key], entry.stamp == probe.stamp, entry.partial == Data(partial),
                  let full = entry.full else { return nil }
            markUsed(probe.key, entry)
            return full
        }
    }

    func remember(full: Data, partial: SHA256.Digest, for probe: Probe) {
        update(probe) { entry in
            entry.partial = Data(partial)
            entry.full = full
        }
    }

    /// Writes the memo if anything changed since the last save (atomic, in the app's own data folder): new entries,
    /// or entries used again (their recency decides what's kept at the limit). Then, when no scan is using it, the
    /// in-memory copy is let go; the next scan reads the file again. Returns false on failure.
    @discardableResult
    public func save() -> Bool {
        guard let fileURL else { return true }
        return saveLock.withLock {
            let blocked = lock.withLock {
                loadIfNeeded()
                return readBlocked
            }
            guard !blocked else { return false }
            let snapshot: Stored? = lock.withLock {
                guard dirty else { return nil }
                if entries.count > Self.limit {
                    let keep = entries.sorted { $0.value.run > $1.value.run }.prefix(Self.limit)
                    entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
                }
                dirty = false
                return Stored(images: ImageHasher.version, run: run, entries: entries)
            }
            if let snapshot {
                do {
                    // Compact (not JSONFile's pretty print): it can hold many thousands of entries.
                    try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try JSONEncoder().encode(snapshot).write(to: fileURL, options: .atomic)
                } catch {
                    lock.withLock { dirty = true } // kept for the next save
                    coreLog.error("content memo save failed: \(error.localizedDescription, privacy: .public)")
                    return false
                }
            }
            lock.withLock {
                guard activeScans == 0, !dirty else { return }
                entries = [:]
                volumes = [:]
                loaded = false
            }
            return true
        }
    }

    /// `save()` on a background queue, so a scan's result shows without waiting for the write.
    public func saveInBackground() {
        DispatchQueue.global(qos: .utility).async { [self] in _ = save() }
    }

    /// Caller holds the lock. A hit moves the entry to this run; that's a change worth saving.
    private func markUsed(_ key: String, _ entry: Entry) {
        guard entry.run != run else { return }
        entries[key]?.run = run
        dirty = true
    }

    private func update(_ probe: Probe, _ change: (inout Entry) -> Void) {
        lock.withLock {
            loadIfNeeded()
            var entry = entries[probe.key].flatMap { $0.stamp == probe.stamp ? $0 : nil }
                ?? Entry(stamp: probe.stamp, run: run)
            change(&entry)
            entry.run = run
            entries[probe.key] = entry
            dirty = true
        }
    }

    /// Volume UUID per device, looked up once per scan (see `beginScan`). Nil for a file system the memo doesn't trust
    /// or a volume without a UUID.
    private func volume(of device: Int32, path: String) -> String? {
        if let known = lock.withLock({ volumes[device] }) { return known }
        let uuid = PathUtils.persistentVolumeUUID(for: path)
        lock.withLock { volumes[device] = .some(uuid) }
        return uuid
    }

    /// "apfs", "hfs", "exfat", "smbfs"…
    static func fileSystemType(_ path: String) -> String? {
        PathUtils.fileSystemType(path)
    }

}
