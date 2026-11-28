import Foundation
import Testing
@testable import HousekeepingCore

/// M26 P2: the banded candidate index gives exactly the groups of the all-pairs greedy loop.
@Suite("Similar images banded clustering")
struct SimilarImageBandingTests {
    /// SplitMix64: the same pictures every run.
    struct Random {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func below(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
        mutating func flipped(_ value: UInt64, bits: Int) -> UInt64 {
            var result = value
            for _ in 0..<bits { result ^= 1 << UInt64(below(64)) }
            return result
        }
    }

    /// `count` random pictures, a third of them planted near-duplicates of an earlier one: 0–8 dHash bits off,
    /// some as mirrors, some with a pHash too far away or flat (0), so every branch of `alike` is exercised.
    static func pictures(_ count: Int, seed: UInt64) -> [SimilarImage] {
        var random = Random(state: seed)
        var images: [SimilarImage] = []
        for index in 0..<count {
            let hash: UInt64, mirrored: UInt64, phash: UInt64, phashMirrored: UInt64
            if index > 0, index % 3 == 0 {
                let base = images[random.below(index)].print
                let flips = random.below(9)
                let mirror = random.below(4) == 0
                hash = random.flipped(mirror ? base.mirrored : base.hash, bits: flips)
                mirrored = random.flipped(mirror ? base.hash : base.mirrored, bits: flips)
                switch random.below(6) {
                case 0: phash = random.flipped(base.phash, bits: 12 + random.below(20)) // too far
                case 1: phash = 0 // flat
                default: phash = random.flipped(base.phash, bits: random.below(11))
                }
                phashMirrored = random.flipped(base.phashMirrored, bits: random.below(11))
            } else {
                hash = random.next(); mirrored = random.next(); phash = random.next(); phashMirrored = random.next()
            }
            let print = ImageHasher.Fingerprint(hash: hash, mirrored: mirrored, phash: phash, phashMirrored: phashMirrored,
                                                pixels: 1 + random.below(5_000_000))
            images.append(SimilarImage(file: ClutterTest.file("/pictures/\(String(format: "%06d", index)).jpg",
                                                              size: Int64(1 + random.below(9_999_999))), print: print))
        }
        return images
    }

    /// The pre-M26 loop: every later image is checked against the seed.
    private static func bruteForce(_ images: [SimilarImage], maxDistance: Int) -> [SimilarGroup] {
        let ordered = images.sorted { $0.file.path < $1.file.path }
        var assigned = [Bool](repeating: false, count: ordered.count)
        var groups: [SimilarGroup] = []
        for seed in ordered.indices where !assigned[seed] {
            var members = [ordered[seed]]
            for other in (seed + 1)..<ordered.count where !assigned[other] {
                if SimilarImageFinder.alike(ordered[seed], ordered[other], maxDistance: maxDistance) {
                    assigned[other] = true
                    members.append(ordered[other])
                }
            }
            guard members.count > 1 else { continue }
            assigned[seed] = true
            groups.append(SimilarGroup(images: members.sorted(by: SimilarImageFinder.betterVersion)))
        }
        return groups
    }

    static func paths(_ groups: [SimilarGroup]) -> [[String]] { groups.map { $0.images.map(\.file.path) } }

    @Test(arguments: [0, 3, 6, 10, 64])
    func bandedGroupsEqualBruteForce(maxDistance: Int) {
        let images = Self.pictures(2_000, seed: 7)
        let expected = Self.paths(Self.bruteForce(images, maxDistance: maxDistance))
        let actual = Self.paths(SimilarImageFinder.cluster(images, maxDistance: maxDistance))
        #expect(actual == expected)
        if maxDistance == 6 {
            #expect(expected.count > 100)
            #expect(expected.contains { $0.count > 2 })
        }
    }

    @Test func shuffledInputGivesTheSameGroups() {
        let images = Self.pictures(1_000, seed: 11)
        let expected = Self.paths(SimilarImageFinder.cluster(images, maxDistance: 6))
        #expect(Self.paths(SimilarImageFinder.cluster(images.reversed(), maxDistance: 6)) == expected)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HK_BENCH"] == "1"))
    func clusterBench() {
        let images = Self.pictures(20_000, seed: 3)
        for (name, run) in [("brute", Self.bruteForce), ("banded", SimilarImageFinder.cluster)] {
            let start = Date()
            let groups = run(images, 6)
            print("BENCH cluster \(name) 20k: \(String(format: "%.3f", Date().timeIntervalSince(start))) s, \(groups.count) groups")
        }
    }
}
