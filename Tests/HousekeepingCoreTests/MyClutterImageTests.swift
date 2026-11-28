import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import HousekeepingCore

@Suite("MyClutter similar images")
struct MyClutterImageTests {
    /// A synthetic "photo": diagonal gradient, a sun and two hills. `variant` changes the scene.
    static func picture(width: Int, height: Int, brightness: CGFloat = 0, variant: Int = 0) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(width) / 320, y: CGFloat(height) / 240)
        let colors = variant == 0
            ? [CGColor(red: 0.1, green: 0.3, blue: 0.7, alpha: 1), CGColor(red: 0.95, green: 0.7, blue: 0.4, alpha: 1)]
            : [CGColor(red: 0.2, green: 0.6, blue: 0.2, alpha: 1), CGColor(red: 0.05, green: 0.05, blue: 0.2, alpha: 1)]
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: variant == 0 ? .zero : CGPoint(x: 320, y: 0),
                                   end: variant == 0 ? CGPoint(x: 320, y: 240) : CGPoint(x: 0, y: 240), options: [])
        if variant == 0 {
            context.setFillColor(CGColor(red: 1, green: 0.9, blue: 0.3, alpha: 1))
            context.fillEllipse(in: CGRect(x: 200, y: 140, width: 70, height: 70))
            context.setFillColor(CGColor(red: 0.15, green: 0.35, blue: 0.15, alpha: 1))
            context.fillEllipse(in: CGRect(x: -60, y: -120, width: 260, height: 220))
            context.fillEllipse(in: CGRect(x: 140, y: -150, width: 300, height: 220))
        } else {
            context.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.4, alpha: 1))
            context.fill(CGRect(x: 30, y: 30, width: 90, height: 170))
            context.fill(CGRect(x: 180, y: 120, width: 120, height: 40))
        }
        if brightness > 0 {
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: brightness))
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
        }
        return context.makeImage()!
    }

    /// The same picture flipped left to right.
    static func mirrored(_ image: CGImage) -> CGImage {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: CGFloat(image.width), y: 0)
        context.scaleBy(x: -1, y: 1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()!
    }

    /// One flat shade: a blank screenshot, a scan of nothing.
    static func flat(_ shade: CGFloat, width: Int = 640, height: Int = 480) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: shade, green: shade, blue: shade, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    static func write(_ image: CGImage, to url: URL, type: UTType = .png) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    @Test func dHashDistanceOnGeneratedImages() throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let base = fx.resolve("~/Pictures/hills.png")
        let brighter = fx.resolve("~/Pictures/hills-edit.jpg")
        let smaller = fx.resolve("~/Desktop/hills-small.png")
        let other = fx.resolve("~/Pictures/city.png")
        try Self.write(Self.picture(width: 640, height: 480), to: base)
        try Self.write(Self.picture(width: 640, height: 480, brightness: 0.08), to: brighter, type: .jpeg)
        try Self.write(Self.picture(width: 160, height: 120), to: smaller)
        try Self.write(Self.picture(width: 640, height: 480, variant: 1), to: other)

        let prints = try [base, brighter, smaller, other].map { try #require(ImageHasher.fingerprint(of: $0)) }
        #expect(ImageHasher.distance(prints[0].hash, prints[1].hash) <= 6)
        #expect(ImageHasher.distance(prints[0].hash, prints[2].hash) <= 6)
        #expect(ImageHasher.distance(prints[0].hash, prints[3].hash) > 6)
        #expect(prints[0].pixels == 640 * 480 && prints[2].pixels == 160 * 120)
        #expect(ImageHasher.fingerprint(of: fx.resolve("~/Pictures/missing.png")) == nil)
    }

    @Test func similarImagesAreGroupedWithBestVersionFirst() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let base = fx.resolve("~/Pictures/hills.png")
        try Self.write(Self.picture(width: 640, height: 480), to: base)
        try Self.write(Self.picture(width: 640, height: 480, brightness: 0.08), to: fx.resolve("~/Pictures/hills-edit.jpg"),
                       type: .jpeg)
        try Self.write(Self.picture(width: 160, height: 120), to: fx.resolve("~/Desktop/hills-small.png"))
        try Self.write(Self.picture(width: 640, height: 480, variant: 1), to: fx.resolve("~/Pictures/city.png"))
        try fx.file("~/Pictures/not-an-image.png", contents: ClutterTest.random(5_000))
        // An exact copy is a duplicate, not an extra "similar" member.
        try fx.dir("~/Downloads")
        try FileManager.default.copyItem(at: base, to: fx.resolve("~/Downloads/hills.png"))
        try ClutterTest.setDates(base, created: ClutterTest.daysAgo(50))

        let report = await ClutterTest.scanner(fx).scan()
        let groups = report.similarSets
        try #require(groups.count == 1)
        #expect(groups[0].members.count == 3)
        #expect(!groups[0].members.contains { $0.hasSuffix("city.png") })
        #expect(!groups[0].members.contains(fx.resolve("~/Downloads/hills.png").path))
        #expect(groups[0].members.last?.hasSuffix("hills-small.png") == true, "the smallest version is never the keeper")
        #expect(report.items(in: "similar.").allSatisfy { !$0.selected }, "similar isn't identical: nothing preselected")
        let all = Set(report.items(in: "similar.").map(\.id))
        #expect(ClutterSelection.keepsOneOfEach(ClutterSelection.constrain(old: [], proposed: all, sets: report.sets),
                                                sets: report.sets))
        #expect(report.duplicateSets.count == 1)
    }

    static func image(_ name: String, hash: UInt64, mirrored: UInt64 = ~0, phash: UInt64 = 1,
                      phashMirrored: UInt64 = ~0) -> SimilarImage {
        SimilarImage(file: ClutterTest.file("/x/\(name)"),
                     print: ImageHasher.Fingerprint(hash: hash, mirrored: mirrored, phash: phash,
                                                    phashMirrored: phashMirrored, pixels: 1))
    }

    @Test func clusteringDoesNotChain() {
        // a–b differ by 4 bits and b–c by 4, but a–c by 8: c must not join a's group.
        let groups = SimilarImageFinder.cluster([Self.image("a", hash: 0), Self.image("b", hash: 0xF),
                                                 Self.image("c", hash: 0xFF)], maxDistance: 6)
        #expect(groups.count == 1)
        #expect(Set(groups[0].images.map(\.file.name)) == ["a", "b"])
    }

    /// M24b: a dHash match needs the pHash within 10 bits as well; a flat image (pHash 0) never groups; a mirrored
    /// copy matches through the mirrored hashes.
    @Test func clusteringGatesOnPHashAndSeesMirrors() {
        func names(_ images: [SimilarImage]) -> [Set<String>] {
            SimilarImageFinder.cluster(images, maxDistance: 6).map { Set($0.images.map(\.file.name)) }
        }
        #expect(names([Self.image("a", hash: 0, phash: 1), Self.image("b", hash: 1, phash: 0xFFFF)]).isEmpty,
                "same dHash, pHash 15 bits apart: not similar")
        #expect(names([Self.image("a", hash: 0, phash: 0), Self.image("b", hash: 0, phash: 0)]).isEmpty,
                "two flat images have nothing to compare")
        #expect(names([Self.image("a", hash: 0, phash: 0x0F), Self.image("b", hash: 3, phash: 0x1F)]) == [["a", "b"]])
        let mirror = [Self.image("a", hash: 0xAAAA, mirrored: 0x5555, phash: 0xF0, phashMirrored: 0x0F),
                      Self.image("b", hash: 0x5555, mirrored: 0xAAAA, phash: 0x0F, phashMirrored: 0xF0)]
        #expect(names(mirror) == [["a", "b"]])
        let farMirror = [Self.image("a", hash: 0xAAAA, mirrored: 0x5555, phash: 0xF0, phashMirrored: 0xFFFF),
                         Self.image("b", hash: 0x5555, mirrored: 0xAAAA, phash: 0x0F, phashMirrored: 0xF0)]
        #expect(names(farMirror).isEmpty, "the mirrored pHash gates the mirrored dHash")
    }

    @Test func mirroredAndFlatFingerprints() throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let hills = Self.picture(width: 640, height: 480)
        try Self.write(hills, to: fx.resolve("~/Pictures/hills.png"))
        try Self.write(Self.mirrored(hills), to: fx.resolve("~/Pictures/hills-mirror.png"))
        try Self.write(Self.picture(width: 640, height: 480, brightness: 0.08), to: fx.resolve("~/Pictures/hills-edit.jpg"),
                       type: .jpeg)
        try Self.write(Self.flat(1), to: fx.resolve("~/Pictures/white.png"))
        try Self.write(Self.flat(0.85), to: fx.resolve("~/Pictures/grey.png"))
        let prints = try ["hills", "hills-mirror", "hills-edit.jpg", "white", "grey"].map { name in
            try #require(ImageHasher.fingerprint(of: fx.resolve("~/Pictures/\(name)\(name.contains(".") ? "" : ".png")")))
        }
        let (original, mirror, edit, white, grey) = (prints[0], prints[1], prints[2], prints[3], prints[4])
        #expect(ImageHasher.distance(original.hash, mirror.hash) > 6, "the plain dHash doesn't see a mirror")
        #expect(ImageHasher.distance(original.mirrored, mirror.hash) <= 6)
        #expect(ImageHasher.distance(original.phashMirrored, mirror.phash) <= 10)
        #expect(ImageHasher.distance(original.phash, edit.phash) <= 10, "brightness doesn't move the pHash")
        #expect(ImageHasher.distance(white.hash, grey.hash) <= 6, "dHash alone would group two blank pictures")
        #expect(white.phash == 0 && grey.phash == 0, "a flat picture has no structure to compare")
    }

    @Test func mirroredCopiesGroupAndFlatPicturesDoNot() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let hills = Self.picture(width: 640, height: 480)
        try Self.write(hills, to: fx.resolve("~/Pictures/hills.png"))
        try Self.write(Self.mirrored(hills), to: fx.resolve("~/Desktop/hills-mirror.png"))
        try Self.write(Self.picture(width: 640, height: 480, brightness: 0.08), to: fx.resolve("~/Pictures/hills-edit.jpg"),
                       type: .jpeg)
        try Self.write(Self.flat(1), to: fx.resolve("~/Pictures/white.png"))
        try Self.write(Self.flat(0.85), to: fx.resolve("~/Pictures/grey.png"))
        try Self.write(Self.flat(0.9, width: 320, height: 240), to: fx.resolve("~/Desktop/blank-screenshot.png"))
        let report = await ClutterTest.scanner(fx).scan()
        let groups = report.similarSets
        try #require(groups.count == 1)
        #expect(Set(groups[0].members.map { ($0 as NSString).lastPathComponent }) == ["hills.png", "hills-mirror.png", "hills-edit.jpg"])
    }

    /// M24b: the memo keeps all four hashes; a memo written by an earlier format answers nothing about images (they are
    /// hashed again) but still answers content digests.
    @Test func memoKeepsAllHashesAndDropsOldImageFormat() throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let picture = fx.resolve("~/Pictures/hills.png")
        try Self.write(Self.picture(width: 640, height: 480), to: picture)
        let memo = ContentMemo(fileURL: nil)
        let probe = try #require(memo.probe(picture.path))
        let print = try #require(ImageHasher.fingerprint(of: picture))
        memo.remember(print, for: probe)
        let back = try #require(memo.image(probe))
        #expect(back.hash == print.hash && back.mirrored == print.mirrored && back.phash == print.phash)
        #expect(back.phashMirrored == print.phashMirrored && back.pixels == print.pixels)

        struct OldStored: Encodable { var run: Int; var entries: [String: ContentMemo.Entry] }
        let partial = SHA256.hash(data: Data("p".utf8))
        let entry = ContentMemo.Entry(stamp: probe.stamp, partial: Data(partial), full: Data([7]), image: 1, mirrored: 2,
                                      phash: 3, phashMirrored: 4, pixels: 5, run: 1)
        let url = fx.roots.appData.appendingPathComponent("content-memo.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(OldStored(run: 1, entries: [probe.key: entry])).write(to: url)
        let old = ContentMemo(fileURL: url)
        #expect(old.image(probe) == nil, "an older image format is hashed again")
        #expect(old.full(probe, partial: partial) == Data([7]), "content digests carry over")
    }
}
