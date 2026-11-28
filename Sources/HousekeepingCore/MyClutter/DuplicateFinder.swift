import CryptoKit
import Foundation
import os

/// One copy in a confirmed duplicate set.
struct DuplicateCopy: Sendable, Hashable {
    let file: ClutterFile
    /// Creation (birth) date, read from the open file while hashing.
    let created: Date
}

/// Identical files: same size, same head/tail hash, same full SHA-256.
struct DuplicateGroup: Sendable {
    let size: Int64
    let copies: [DuplicateCopy]
}

/// Finds duplicate files: group by size → hash the first and last 16 KB → full SHA-256 of the
/// survivors. Read-only. Hard links are one file, not duplicates. Placeholders and packages are
/// never read.
struct DuplicateFinder: Sendable {
    var minimumSize: Int64 = 32_768
    var progress: ScanProgress?
    var threadCount = max(2, ProcessInfo.processInfo.activeProcessorCount)
    /// Test hook: called with every path just before it is opened for reading.
    var onRead: (@Sendable (String) -> Void)?
    /// M19: full digests of unchanged files from earlier scans (nil: hash everything).
    var memo: ContentMemo?

    struct Outcome: Sendable {
        var groups: [DuplicateGroup] = []
        /// iCloud placeholders with the same name and size as a local file: possible copies, never checked.
        var unchecked: [ClutterFile] = []
        /// Files that couldn't be read (permission denied, changed while scanning).
        var unreadable = 0
        var candidates = 0
        var fullHashed = 0
        var bytesRead: Int64 = 0
        /// M19 stage figures: full digests taken from the memo instead of reading the file, and time per stage.
        var fullFromMemo = 0
        var partialSeconds: Double = 0
        var fullSeconds: Double = 0
        var partialBytes: Int64 = 0
    }

    func find(in files: [ClutterFile]) -> Outcome {
        var outcome = Outcome()
        var placeholders: [ClutterFile] = []
        var seenInodes = Set<InodeKey>()
        var bySize: [Int64: [ClutterFile]] = [:]
        for file in files where !file.isPackage && file.logicalSize >= max(1, minimumSize) {
            if file.isDataless {
                placeholders.append(file)
                continue
            }
            // Hard links share one inode: they're the same file, not copies of it.
            guard seenInodes.insert(InodeKey(device: file.device, inode: file.inode)).inserted else { continue }
            bySize[file.logicalSize, default: []].append(file)
        }
        let sized = bySize.values.filter { $0.count > 1 }.flatMap { $0 }
        outcome.unchecked = placeholders.filter { placeholder in
            (bySize[placeholder.logicalSize] ?? []).contains { $0.name == placeholder.name }
        }
        .sorted { $0.path < $1.path }
        outcome.candidates = sized.count
        guard !sized.isEmpty, !isCancelled else { return outcome }

        // Stage 2: head + tail.
        var clock = Date()
        let partials = hash(sized) { hasher, file in hasher.partial(path: file.path, expectedSize: file.logicalSize) }
        outcome.partialSeconds = Date().timeIntervalSince(clock)
        outcome.partialBytes = partials.bytesRead
        var byPartial: [PartialKey: [(ClutterFile, ContentHasher.Partial)]] = [:]
        for (file, result) in zip(sized, partials.results) {
            guard case .success(let partial)? = result else {
                if case .failure? = result { outcome.unreadable += 1 }
                continue
            }
            byPartial[PartialKey(size: file.logicalSize, digest: partial.digest), default: []].append((file, partial))
        }
        outcome.bytesRead += partials.bytesRead
        let survivors = byPartial.values.filter { $0.count > 1 }
        guard !isCancelled else { return outcome }

        // Stage 3: full hash, only where head + tail didn't already cover the whole file.
        var groups: [DuplicateGroup] = []
        var needFull: [(file: ClutterFile, created: Date)] = []
        var partialByPath: [String: SHA256.Digest] = [:]
        for bucket in survivors {
            if bucket[0].1.coversWholeFile {
                groups.append(DuplicateGroup(size: bucket[0].0.logicalSize,
                                             copies: bucket.map { DuplicateCopy(file: $0.0, created: $0.1.created) }))
            } else {
                needFull.append(contentsOf: bucket.map { ($0.0, $0.1.created) })
                for (file, partial) in bucket { partialByPath[file.path] = partial.digest }
            }
        }
        // Largest first (an idea from fclones' per-device scheduling, MIT): a big file picked up last would run alone.
        needFull.sort { ($0.file.logicalSize, $0.file.path) > ($1.file.logicalSize, $1.file.path) }
        clock = Date()
        let memo = memo
        let fromMemo = OSAllocatedUnfairLock(initialState: 0) // this scan's hits only
        let partialsByPath = partialByPath
        let fulls = hash(needFull.map(\.file)) { hasher, file -> Result<Data, ContentHasher.Failure> in
            // The memo answers only for an unchanged file whose fresh head+tail digest matches the stored one.
            guard let memo, let partial = partialsByPath[file.path], let probe = memo.probe(file.path),
                  probe.stamp.size == file.logicalSize else {
                return hasher.full(path: file.path, expectedSize: file.logicalSize).map { Data($0) }
            }
            if let cached = memo.full(probe, partial: partial) {
                fromMemo.withLock { $0 += 1 }
                return .success(cached)
            }
            return hasher.full(path: file.path, expectedSize: file.logicalSize).map { digest in
                let bytes = Data(digest)
                memo.remember(full: bytes, partial: partial, for: probe)
                return bytes
            }
        }
        outcome.fullSeconds = Date().timeIntervalSince(clock)
        outcome.fullHashed = needFull.count
        outcome.fullFromMemo = fromMemo.withLock { $0 }
        outcome.bytesRead += fulls.bytesRead
        var byFull: [FullKey: [DuplicateCopy]] = [:]
        for ((file, created), result) in zip(needFull, fulls.results) {
            guard case .success(let digest)? = result else {
                if case .failure? = result { outcome.unreadable += 1 }
                continue
            }
            byFull[FullKey(size: file.logicalSize, digest: digest), default: []].append(DuplicateCopy(file: file, created: created))
        }
        groups += byFull.values.filter { $0.count > 1 }.map { DuplicateGroup(size: $0[0].file.logicalSize, copies: $0) }
        outcome.groups = groups.sorted { ($0.size * Int64($0.copies.count - 1), $0.copies[0].file.path)
                                         > ($1.size * Int64($1.copies.count - 1), $1.copies[0].file.path) }
        return outcome
    }

    private var isCancelled: Bool { progress?.isCancelled ?? false }

    private func hash<T: Sendable>(
        _ files: [ClutterFile],
        _ work: @escaping @Sendable (ContentHasher, ClutterFile) -> Result<T, ContentHasher.Failure>
    ) -> (results: [Result<T, ContentHasher.Failure>?], bytesRead: Int64) {
        let progress = progress
        let onRead = onRead
        let total = ByteTally()
        let results = Parallel.map(
            count: files.count, threads: threadCount, cancelled: { progress?.isCancelled ?? false },
            makeState: { () -> ContentHasher in
                ReadOnlyIO.prepareThread()
                let hasher = ContentHasher()
                hasher.onRead = onRead
                if let progress { hasher.cancelled = { progress.isCancelled } }
                return hasher
            },
            finish: { hasher in total.add(hasher.bytesRead) }
        ) { hasher, index in
            let file = files[index]
            if index % Parallel.batch == 0 { progress?.record(path: file.path, items: min(Parallel.batch, files.count - index)) }
            return work(hasher, file)
        }
        return (results, total.value)
    }
}

private struct InodeKey: Hashable {
    let device: Int32
    let inode: UInt64
}

private struct PartialKey: Hashable {
    let size: Int64
    let digest: SHA256.Digest
}

private struct FullKey: Hashable {
    let size: Int64
    let digest: Data
}

private final class ByteTally: @unchecked Sendable {
    private let lock = NSLock()
    private var total: Int64 = 0
    func add(_ bytes: Int64) { lock.withLock { total += bytes } }
    var value: Int64 { lock.withLock { total } }
}
