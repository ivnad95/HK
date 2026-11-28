import CryptoKit
import Darwin
import Foundation

/// Read-only content hashing for the duplicate finder.
///
/// Files are opened `O_RDONLY | O_NOFOLLOW` and only read. Placeholders are refused before any
/// read, and the calling thread should run `ReadOnlyIO.prepareThread()` first so neither iCloud
/// downloads nor access-time updates happen. Not thread-safe: one hasher per thread.
final class ContentHasher {
    /// Bytes hashed at each end of a bigger file for the partial hash. M19: 16 KB (was 64 KB); fclones and dskDitto
    /// (MIT / Apache-2.0) settle on 4 KB, but a little more keeps files with equal headers apart.
    static let edge = 16 * 1024
    /// Files up to this size are read whole in the partial stage, so their partial hash is final.
    static let wholeFileLimit: Int64 = 128 * 1024

    enum Failure: Error, Equatable {
        case open(Int32)
        case read(Int32)
        /// Size or type changed since the walk, or the file is an iCloud placeholder.
        case changed
    }

    struct Partial {
        let digest: SHA256.Digest
        let created: Date
        /// The head and tail together cover the whole file, so this is also the full hash.
        let coversWholeFile: Bool
    }

    private let capacity = 1 << 20
    private let buffer: UnsafeMutableRawPointer
    private(set) var bytesRead: Int64 = 0
    var onRead: (@Sendable (String) -> Void)?
    /// M26 P3: asked before every 1 MiB chunk; true stops the read, so Stop lands within one chunk of a multi-GB file.
    /// The result is `.changed`, which the finder already counts and drops (a cancelled scan's outcome is discarded).
    var cancelled: (@Sendable () -> Bool)?

    init() {
        buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
    }

    deinit { buffer.deallocate() }

    /// SHA-256 over the first and last 16 KB, or over the whole file when it's 128 KB or less.
    func partial(path: String, expectedSize: Int64) -> Result<Partial, Failure> {
        withOpenFile(path, expectedSize: expectedSize, sequential: false) { fd, info in
            var hasher = SHA256()
            let size = Int64(info.st_size)
            let whole = size <= Self.wholeFileLimit
            let head = whole ? Int(size) : Self.edge
            if case .failure(let error) = readFully(fd, offset: 0, count: head, into: &hasher) { return .failure(error) }
            if !whole {
                let tailStart = size - Int64(Self.edge)
                if case .failure(let error) = readFully(fd, offset: tailStart, count: Self.edge, into: &hasher) {
                    return .failure(error)
                }
            }
            let created = Date(timeIntervalSince1970: TimeInterval(info.st_birthtimespec.tv_sec))
            return .success(Partial(digest: hasher.finalize(), created: created, coversWholeFile: whole))
        }
    }

    /// SHA-256 of the whole file.
    func full(path: String, expectedSize: Int64) -> Result<SHA256.Digest, Failure> {
        withOpenFile(path, expectedSize: expectedSize, sequential: true) { fd, info in
            var hasher = SHA256()
            if case .failure(let error) = readFully(fd, offset: 0, count: Int(info.st_size), into: &hasher) {
                return .failure(error)
            }
            return .success(hasher.finalize())
        }
    }

    private func withOpenFile<T>(_ path: String, expectedSize: Int64, sequential: Bool,
                                 _ body: (Int32, stat) -> Result<T, Failure>) -> Result<T, Failure> {
        // Check before opening: a placeholder is never opened at all.
        var info = stat()
        guard lstat(path, &info) == 0 else { return .failure(.open(errno)) }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0,
              Int64(info.st_size) == expectedSize else { return .failure(.changed) }
        onRead?(path)
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return .failure(.open(errno)) }
        defer { close(fd) }
        guard fstat(fd, &info) == 0 else { return .failure(.open(errno)) }
        guard (info.st_mode & S_IFMT) == S_IFREG, Int64(info.st_size) == expectedSize else { return .failure(.changed) }
        // Big sequential reads shouldn't push everything else out of the file cache.
        if sequential && expectedSize > 8 * Int64(capacity) { _ = fcntl(fd, F_NOCACHE, 1) }
        return body(fd, info)
    }

    private func readFully(_ fd: Int32, offset: Int64, count: Int, into hasher: inout SHA256) -> Result<Void, Failure> {
        var position = offset
        var remaining = count
        while remaining > 0 {
            if cancelled?() == true { return .failure(.changed) }
            let chunk = min(remaining, capacity)
            let got = pread(fd, buffer, chunk, off_t(position))
            if got < 0 {
                if errno == EINTR { continue }
                return .failure(.read(errno))
            }
            if got == 0 { return .failure(.changed) } // shrank while reading
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: got))
            position += Int64(got)
            remaining -= got
            bytesRead += Int64(got)
        }
        return .success(())
    }
}

/// Runs work items on several threads, each with its own per-thread state (e.g. a hasher).
enum Parallel {
    /// M26 P8: indices are claimed in runs of this many, so the shared counter is taken (and cancellation asked) once
    /// per run, not per item. Callers that report progress do so once per run: `index % batch == 0`.
    static let batch = 16

    static func map<State, Output: Sendable>(
        count: Int, threads: Int, batch: Int = Parallel.batch, cancelled: @escaping @Sendable () -> Bool = { false },
        makeState: @escaping @Sendable () -> State,
        finish: @escaping @Sendable (State) -> Void = { _ in },
        _ body: @escaping @Sendable (inout State, Int) -> Output
    ) -> [Output?] {
        guard count > 0 else { return [] }
        let box = ParallelBox<Output>(count: count)
        DispatchQueue.concurrentPerform(iterations: max(1, min(threads, count, 64))) { _ in
            var state = makeState()
            var local: [(Int, Output)] = []
            while !cancelled(), let run = box.claim(max(1, batch)) {
                for index in run { local.append((index, body(&state, index))) }
            }
            finish(state)
            box.store(local)
        }
        return box.results
    }
}

private final class ParallelBox<Output>: @unchecked Sendable {
    private let lock = NSLock()
    private var next = 0
    private let count: Int
    private(set) var results: [Output?]

    init(count: Int) {
        self.count = count
        results = Array(repeating: nil, count: count)
    }

    /// The next run of up to `size` indices, or nil when every index has been handed out.
    func claim(_ size: Int) -> Range<Int>? {
        lock.withLock {
            guard next < count else { return nil }
            let start = next
            next = min(count, next + size)
            return start..<next
        }
    }

    func store(_ local: [(Int, Output)]) {
        lock.withLock { for (index, value) in local { results[index] = value } }
    }
}
