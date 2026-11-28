import CoreGraphics
import Darwin
import Foundation
import os
import ImageIO

/// Perceptual hashes over a small ImageIO thumbnail. Read-only.
///
/// M24b: the mirrored dHash is an idea from czkawka's GeometricInvariance (MIT, Rafał Mikrut); the pHash gate is
/// after imagehash (BSD-2-Clause), see `PerceptualHash`.
enum ImageHasher {
    /// Bumped when the hashes change; memo entries written by another version are hashed again.
    static let version = 2

    struct Fingerprint: Sendable {
        /// dHash: 9×8 grey pixels, bit = pixel brighter than its right-hand neighbour.
        let hash: UInt64
        /// The dHash of the left-right mirrored picture, from the same pixels: a flipped copy matches.
        let mirrored: UInt64
        /// pHash (`PerceptualHash`), and the mirrored picture's; 0 is a flat picture with nothing to compare.
        let phash: UInt64
        let phashMirrored: UInt64
        /// Pixel count of the full image (to suggest keeping the biggest version).
        let pixels: Int
    }

    /// All hashes from one decode. Returns nil when ImageIO can't decode the file.
    static func fingerprint(of url: URL) -> Fingerprint? {
        guard let provider = ReadOnlyImageFile.provider(for: url.path),
              let source = CGImageSourceCreateWithDataProvider(provider, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }
        var pixels = 0
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let width = (properties[kCGImagePropertyPixelWidth] as? Int) ?? 0
            let height = (properties[kCGImagePropertyPixelHeight] as? Int) ?? 0
            pixels = width * height
        }
        let options: [CFString: Any] = [
            // Always decode the image itself: an embedded EXIF thumbnail can be stale after edits.
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let gradient = dHashes(thumbnail), let spectral = PerceptualHash.hashes(thumbnail) else { return nil }
        return Fingerprint(hash: gradient.plain, mirrored: gradient.mirrored, phash: spectral.plain,
                           phashMirrored: spectral.mirrored, pixels: pixels)
    }

    /// dHash of the picture and of its left-right mirror, from one 9×8 grey buffer. The mirror's hash is not the
    /// bit-reversed hash: a tie between neighbours compares the other way round.
    static func dHashes(_ image: CGImage) -> (plain: UInt64, mirrored: UInt64)? {
        let width = 9, height = 8
        guard let grey = greyPixels(image, width: width, height: height) else { return nil }
        var plain: UInt64 = 0, mirrored: UInt64 = 0
        for row in 0..<height {
            let start = row * width
            for column in 0..<(width - 1) {
                plain = (plain << 1) | (grey[start + column] > grey[start + column + 1] ? 1 : 0)
                let flipped = start + width - 1 - column
                mirrored = (mirrored << 1) | (grey[flipped] > grey[flipped - 1] ? 1 : 0)
            }
        }
        return (plain, mirrored)
    }

    /// The image drawn as `width`×`height` grey pixels, row-major. Nil when a context can't be made.
    static func greyPixels(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var grey = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = grey.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? grey : nil
    }

    static func distance(_ lhs: UInt64, _ rhs: UInt64) -> Int { (lhs ^ rhs).nonzeroBitCount }
}

/// Feeds ImageIO from our own file descriptor (`O_NOFOLLOW`, `pread` on the calling thread), so the
/// thread's read-only I/O policy applies: no access-time updates, no iCloud downloads. Opening a
/// URL directly lets ImageIO read through its own paths, which did bump access times.
final class ReadOnlyImageFile {
    let fd: Int32

    private init(fd: Int32) { self.fd = fd }
    deinit { close(fd) }

    static func provider(for path: String) -> CGDataProvider? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let file = ReadOnlyImageFile(fd: fd)
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0, getBytePointer: nil, releaseBytePointer: nil,
            getBytesAtPosition: { info, buffer, position, count in
                guard let info else { return 0 }
                let file = Unmanaged<ReadOnlyImageFile>.fromOpaque(info).takeUnretainedValue()
                let got = pread(file.fd, buffer, count, position)
                return got < 0 ? 0 : got
            },
            releaseInfo: { info in
                guard let info else { return }
                Unmanaged<ReadOnlyImageFile>.fromOpaque(info).release()
            })
        return CGDataProvider(directInfo: Unmanaged.passRetained(file).toOpaque(), size: off_t(info.st_size),
                              callbacks: &callbacks)
    }
}

/// A group of images that look nearly the same.
struct SimilarGroup: Sendable {
    /// Best version first (most pixels, then biggest file, then oldest).
    let images: [SimilarImage]
}

struct SimilarImage: Sendable {
    let file: ClutterFile
    let print: ImageHasher.Fingerprint
}

/// Groups images whose dHashes (plain or mirrored) are within `maxDistance` bits of each other and whose pHashes
/// agree (`PerceptualHash.maxDistance`).
struct SimilarImageFinder: Sendable {
    var maxDistance = 6
    var maxImages = 20_000
    var progress: ScanProgress?
    var threadCount = max(2, ProcessInfo.processInfo.activeProcessorCount)
    /// M19: fingerprints of unchanged images from earlier scans (nil: decode every image).
    var memo: ContentMemo?

    struct Outcome: Sendable {
        var groups: [SimilarGroup] = []
        var hashed = 0
        var capped = false
        /// M19: fingerprints taken from the memo instead of decoding the image.
        var fromMemo = 0
        /// M26: decoding (or memo lookup) versus clustering, in seconds.
        var fingerprintSeconds = 0.0
        var clusterSeconds = 0.0
    }

    func find(in images: [ClutterFile]) -> Outcome {
        var outcome = Outcome()
        let eligible = images.filter { !$0.isDataless && !$0.isPackage }
        // Biggest first, so a cap drops thumbnails rather than photos.
        let sorted = eligible.sorted { ($0.allocatedSize, $0.path) > ($1.allocatedSize, $1.path) }
        let picked = Array(sorted.prefix(maxImages))
        outcome.capped = sorted.count > picked.count
        let progress = progress
        let memo = memo
        let fromMemo = OSAllocatedUnfairLock(initialState: 0) // this scan's hits only
        var clock = Date()
        let prints = Parallel.map(count: picked.count, threads: threadCount,
                                  cancelled: { progress?.isCancelled ?? false },
                                  makeState: { ReadOnlyIO.prepareThread() }) { _, index -> ImageHasher.Fingerprint? in
            let path = picked[index].path
            if index % Parallel.batch == 0 { progress?.record(path: path, items: min(Parallel.batch, picked.count - index)) }
            // The stamp is read before the image, so a change during decoding can't be remembered as unchanged.
            let probe = memo?.probe(path)
            if let probe, let cached = memo?.image(probe) {
                fromMemo.withLock { $0 += 1 }
                return cached
            }
            let print = ImageHasher.fingerprint(of: URL(fileURLWithPath: path))
            if let probe, let print { memo?.remember(print, for: probe) }
            return print
        }
        outcome.fromMemo = fromMemo.withLock { $0 }
        let hashed = zip(picked, prints).compactMap { file, print -> SimilarImage? in
            guard let print = print ?? nil else { return nil }
            return SimilarImage(file: file, print: print)
        }
        outcome.hashed = hashed.count
        outcome.fingerprintSeconds = Date().timeIntervalSince(clock)
        clock = Date()
        outcome.groups = Self.cluster(hashed, maxDistance: maxDistance)
        outcome.clusterSeconds = Date().timeIntervalSince(clock)
        return outcome
    }

    /// Greedy clustering around seeds, in a fixed order. Unlike connected components, a chain
    /// of small differences can't pull very different images into one group.
    ///
    /// M26 P2: a seed's candidates come from a banded index of every image's dHash instead of every later image.
    /// With the 64 bits cut into `maxDistance + 1` bands, two hashes within `maxDistance` bits agree on at least one
    /// band (pigeonhole), so the lists for the seed's hash and its mirrored hash hold everything `alike` could accept.
    /// Same seeds, same order, same `alike`: the groups are those of the all-pairs loop.
    static func cluster(_ images: [SimilarImage], maxDistance: Int) -> [SimilarGroup] {
        let ordered = images.sorted { $0.file.path < $1.file.path }
        let index = DHashBands(ordered.map(\.print.hash), maxDistance: maxDistance)
        var assigned = [Bool](repeating: false, count: ordered.count)
        var considered = [Int](repeating: -1, count: ordered.count) // the last seed each image was checked against
        var groups: [SimilarGroup] = []
        for seed in ordered.indices where !assigned[seed] {
            var members = [ordered[seed]]
            let print = ordered[seed].print
            for query in [print.hash, print.mirrored] {
                index.forEachCandidate(of: query) { other in
                    guard other > seed, !assigned[other], considered[other] != seed else { return }
                    considered[other] = seed
                    if alike(ordered[seed], ordered[other], maxDistance: maxDistance) {
                        assigned[other] = true
                        members.append(ordered[other])
                    }
                }
            }
            guard members.count > 1 else { continue }
            assigned[seed] = true
            groups.append(SimilarGroup(images: members.sorted(by: Self.betterVersion)))
        }
        return groups
    }

    /// Similar when the dHash (or the mirrored dHash) is within `maxDistance` and the pHash of the same orientation
    /// within `PerceptualHash.maxDistance`. A pHash of 0 is a flat picture: nothing to compare, never similar.
    static func alike(_ lhs: SimilarImage, _ rhs: SimilarImage, maxDistance: Int) -> Bool {
        let (a, b) = (lhs.print, rhs.print)
        guard a.phash != 0, b.phash != 0 else { return false }
        if ImageHasher.distance(a.hash, b.hash) <= maxDistance,
           ImageHasher.distance(a.phash, b.phash) <= PerceptualHash.maxDistance { return true }
        return ImageHasher.distance(a.mirrored, b.hash) <= maxDistance
            && ImageHasher.distance(a.phashMirrored, b.phash) <= PerceptualHash.maxDistance
    }

    static func betterVersion(_ lhs: SimilarImage, _ rhs: SimilarImage) -> Bool {
        if lhs.print.pixels != rhs.print.pixels { return lhs.print.pixels > rhs.print.pixels }
        if lhs.file.allocatedSize != rhs.file.allocatedSize { return lhs.file.allocatedSize > rhs.file.allocatedSize }
        if lhs.file.modified != rhs.file.modified { return lhs.file.modified < rhs.file.modified }
        return lhs.file.path < rhs.file.path
    }
}

/// M26 P2: posting lists of image indices per (band, band value) of the dHash. Looking a hash up walks the list
/// of each of its bands; the lists can repeat an index, callers dedupe.
struct DHashBands {
    private struct Key: Hashable {
        let band: Int
        let value: UInt64
    }

    /// Bit widths of the bands, high bits first; empty when any pair qualifies (then there's one list of everything).
    private let widths: [Int]
    private var lists: [Key: [Int32]] = [:]

    init(_ hashes: [UInt64], maxDistance: Int) {
        if maxDistance >= 64 {
            widths = []
        } else {
            let count = max(1, maxDistance + 1)
            widths = (0..<count).map { 64 / count + ($0 < 64 % count ? 1 : 0) }
        }
        for (index, hash) in hashes.enumerated() {
            for key in keys(of: hash) { lists[key, default: []].append(Int32(index)) }
        }
    }

    private func keys(of hash: UInt64) -> [Key] {
        guard !widths.isEmpty else { return [Key(band: 0, value: 0)] }
        var keys: [Key] = []
        keys.reserveCapacity(widths.count)
        var shift = 64
        for (band, width) in widths.enumerated() {
            shift -= width
            let mask: UInt64 = width == 64 ? .max : (1 << UInt64(width)) - 1
            keys.append(Key(band: band, value: (hash >> UInt64(shift)) & mask))
        }
        return keys
    }

    /// Every index whose hash shares a band with `hash`, list by list (an index can come up more than once).
    func forEachCandidate(of hash: UInt64, _ body: (Int) -> Void) {
        for key in keys(of: hash) {
            guard let list = lists[key] else { continue }
            for index in list { body(Int(index)) }
        }
    }
}

/// Small thumbnails for review rows, read through the same read-only path as fingerprinting.
public enum ImageThumbnails {
    public static func thumbnail(path: String, maxPixelSize: Int) -> CGImage? {
        ReadOnlyIO.prepareThread()
        guard let provider = ReadOnlyImageFile.provider(for: path),
              let source = CGImageSourceCreateWithDataProvider(provider, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
