import Foundation
import Testing
@testable import HousekeepingCore

/// M26 P7: Smart Care's duplicates-only scan skips the Downloads and Empty lenses (and the walk's folder facts, empty
/// files and their guard checks); the duplicate sets are the full scan's.
@Suite("Clutter duplicates-only options")
struct ClutterDuplicatesOnlyTests {
    @Test func duplicatesOnlySkipsDownloadsAndEmptiesButKeepsTheSets() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let payload = ClutterTest.random(4_000)
        try fx.file("~/Desktop/report.pdf", contents: payload)
        try fx.file("~/Documents/copy of report.pdf", contents: payload)
        try fx.file("~/Desktop/other.bin", contents: ClutterTest.random(4_000))
        try fx.file("~/Desktop/empty.txt", bytes: 0)
        try fx.dir("~/Desktop/Old")
        try ClutterTest.setDates(fx.resolve("~/Desktop/Old"), created: ClutterTest.daysAgo(30))
        try fx.file("~/Downloads/installer.dmg", bytes: 500)

        let full = await ClutterTest.scanner(fx).scan()
        #expect(full.duplicateSets.count == 1)
        #expect(!full.items(in: "tidy.").isEmpty)
        #expect(!full.items(in: "downloads.").isEmpty)
        #expect(full.includesDownloads)

        let only = await ClutterTest.scanner(fx, tweak: { options in
            let flags = ClutterOptions.duplicatesOnly
            options.includeDownloads = flags.includeDownloads
            options.includeEmpties = flags.includeEmpties
            options.useSpotlight = flags.useSpotlight
            options.largeMinimum = flags.largeMinimum
            options.imageMinimum = flags.imageMinimum
            options.maxImages = flags.maxImages
        }).scan()
        #expect(only.duplicateSets.map(\.members) == full.duplicateSets.map(\.members))
        #expect(only.items(in: "dupes.").map(\.id) == full.items(in: "dupes.").map(\.id))
        #expect(only.items(in: "dupes.").allSatisfy { $0.canTrash })
        #expect(only.items(in: "tidy.").isEmpty)
        #expect(!only.result.categories.contains { $0.id.hasPrefix("tidy.") })
        #expect(only.items(in: "downloads.").isEmpty)
        #expect(!only.includesDownloads)
        #expect(only.stats.filesSeen == full.stats.filesSeen)
    }
}
