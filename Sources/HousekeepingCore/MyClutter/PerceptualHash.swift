import Accelerate
import CoreGraphics

/// pHash after imagehash (BSD-2-Clause, Johannes Buchner): the picture as 32×32 grey, a 2-D DCT-II (Accelerate's
/// vDSP), the top-left 8×8 coefficients, bit = coefficient > their median. The pixel mean is taken off first, so the
/// DC term is 0 and a perfectly flat picture (a blank screenshot, a solid fill) hashes to exactly 0: it has no
/// low-frequency structure, and `SimilarImageFinder` never groups a 0.
///
/// dHash collides on near-uniform pictures because tiny gradients decide every bit; the DCT block is robust to
/// brightness and gamma and tells flat pictures apart, so it gates the dHash match (distance ≤ 10, the rule
/// imagehash and czkawka both cite). See THIRD_PARTY_NOTICES.md.
enum PerceptualHash {
    static let side = 32
    static let kept = 8
    /// Hamming distance at or below which two pHashes agree.
    static let maxDistance = 10

    /// The pHash of `image` and of its left-right mirror, from one transform. Nil when the image can't be drawn.
    static func hashes(_ image: CGImage) -> (plain: UInt64, mirrored: UInt64)? {
        guard let grey = ImageHasher.greyPixels(image, width: side, height: side),
              let block = lowFrequencies(grey) else { return nil }
        // A left-right flip negates every odd horizontal frequency (cos(πk − θ) = (−1)^k cos θ), so the mirror's
        // block costs no second transform.
        let mirroredBlock = block.enumerated().map { index, value in index % kept % 2 == 1 ? -value : value }
        return (bits(block), bits(mirroredBlock))
    }

    /// Row-major top-left `kept`×`kept` block of the 2-D DCT-II of the mean-removed pixels.
    static func lowFrequencies(_ grey: [UInt8]) -> [Float]? {
        // M26 P8 measured a per-thread setup at ~1 µs per picture out of ~13: not worth the plumbing; one per picture.
        guard let dct = vDSP.DCT(count: side, transformType: .II) else { return nil }
        let mean = Float(grey.reduce(0) { $0 + Int($1) }) / Float(grey.count)
        let pixels = grey.map { Float($0) - mean }
        // Every row (each column transform needs all of them), then only the columns that are kept.
        let rows = (0..<side).flatMap { row in dct.transform(Array(pixels[row * side..<(row + 1) * side])) }
        let columns = (0..<kept).map { column in dct.transform((0..<side).map { rows[$0 * side + column] }) }
        return (0..<kept).flatMap { row in (0..<kept).map { column in columns[column][row] } }
    }

    static func bits(_ block: [Float]) -> UInt64 {
        let sorted = block.sorted()
        let median = (sorted[block.count / 2 - 1] + sorted[block.count / 2]) / 2
        return block.reduce(0) { hash, value in (hash << 1) | (value > median ? 1 : 0) }
    }
}
