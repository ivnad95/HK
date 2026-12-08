import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Disk space texts")
struct DiskSpaceFormatTests {
    private let english = Locale(identifier: "en_US")

    @Test(arguments: [
        (Int64(58_412_000_000), "58.4 GB"),
        (494_384_795_648, "494.4 GB"),
        (58_450_000_000, "58.5 GB"), // half away from zero, exactly at .x5
        (58_449_999_999, "58.4 GB"),
        (1_000_000_000, "1.0 GB"),
        (999_949_999_999, "999.9 GB"),
        (999_950_000_000, "1.00 TB"), // would read 1000.0 GB
        (1_250_000_000_000, "1.25 TB"),
        (2_000_000_000_000, "2.00 TB"),
        (300_000_000, "300 MB"),
        (999_600_000, "1.0 GB"), // would read 1000 MB
        (7_340_000, "7.3 MB"),
        (9_940_000, "9.9 MB"),
        (9_960_000, "10 MB"), // would read 10.0 MB
        (1_000_000, "1.0 MB"),
        (512_000, "512 KB"),
        (1_499, "1 KB"),
        (1_500, "2 KB"),
        (999, "999 bytes"),
        (1, "1 byte"),
        (0, "0 KB"),
    ])
    func bytes(value: Int64, expected: String) {
        #expect(DiskSpaceFormat.bytes(value, locale: english) == expected)
    }

    @Test func extremesDoNotOverflow() {
        #expect(DiskSpaceFormat.bytes(.max, locale: english) == "9.22 EB")
        #expect(DiskSpaceFormat.bytes(.min, locale: english) == "\u{2212}9.22 EB")
    }

    @Test func changesCarryASign() {
        #expect(DiskSpaceFormat.change(1_200_000_000, locale: english) == "+1.2 GB")
        #expect(DiskSpaceFormat.change(-300_000_000, locale: english) == "\u{2212}300 MB")
        #expect(DiskSpaceFormat.change(50_000_000, locale: english) == "+50 MB")
        #expect(DiskSpaceFormat.change(0, locale: english) == "0 KB")
    }

    @Test func freeAndTotal() {
        #expect(DiskSpaceFormat.free(58_412_000_000, locale: english) == "58.4 GB free")
        #expect(DiskSpaceFormat.total(494_384_795_648, locale: english) == "of 494.4 GB")
    }

    @Test func usesTheLocaleDecimalSeparator() {
        #expect(DiskSpaceFormat.bytes(58_412_000_000, locale: Locale(identifier: "de_DE")) == "58,4 GB")
        #expect(DiskSpaceFormat.bytes(1_250_000_000_000, locale: Locale(identifier: "fr_FR")) == "1,25 TB")
    }

    @Test func purgeableIsMentionedAboveOneGigabyte() {
        let disk = DiskStatus(name: "Disk", total: 494_000_000_000, available: 52_800_000_000, plainAvailable: 15_200_000_000)
        #expect(disk.purgeable == 37_600_000_000)
        #expect(DiskSpaceFormat.purgeableNote(disk, locale: english) == "Includes 37.6 GB macOS can free automatically")
        let exactlyOne = DiskStatus(name: "Disk", total: 10, available: 2_000_000_000, plainAvailable: 1_000_000_000)
        #expect(DiskSpaceFormat.purgeableNote(exactlyOne, locale: english) == nil) // "more than 1 GB"
        let justOver = DiskStatus(name: "Disk", total: 10, available: 2_000_000_001, plainAvailable: 1_000_000_000)
        #expect(DiskSpaceFormat.purgeableNote(justOver, locale: english) == "Includes 1.0 GB macOS can free automatically")
        #expect(DiskSpaceFormat.purgeableNote(DiskStatus(name: "Disk", total: 10, available: 5), locale: english) == nil)
        #expect(DiskSpaceFormat.purgeableNote(nil, locale: english) == nil)
        // Plain free space above Finder's figure (seen when "important usage" reads 0): nothing purgeable.
        #expect(DiskStatus(name: "Disk", total: 10, available: 5, plainAvailable: 9).purgeable == 0)
    }

    @Test func trashNotes() {
        let full = TrashStatus(state: .measured, bytes: 12_300_000_000, items: 3)
        #expect(TrashUsage.note(full, locale: english) == "12.3 GB in the \(TrashWording.name), empty it to free the space")
        #expect(TrashUsage.note(TrashStatus(state: .measured), locale: english) == nil)
        #expect(TrashUsage.note(TrashStatus(state: .needsFullDiskAccess)) == "Measuring the \(TrashWording.name) needs Full Disk Access")
        #expect(TrashUsage.note(TrashStatus(state: .unavailable("I/O error"))) == nil)
        #expect(TrashUsage.note(nil) == nil)
        #expect(TrashUsage.summaryLine(full, locale: english) == "12.3 GB in the \(TrashWording.name), empty it to free the space")
        #expect(TrashUsage.summaryLine(TrashStatus(state: .measured)) == "The \(TrashWording.name) is empty")
        #expect(TrashUsage.summaryLine(TrashStatus(state: .needsFullDiskAccess)) == "Measuring the \(TrashWording.name) needs Full Disk Access")
        #expect(TrashUsage.summaryLine(TrashStatus(state: .unavailable("I/O error"))) == "The \(TrashWording.name) can't be measured: I/O error")
    }
}

@Suite("Disk space change detection")
struct DiskSpaceChangeTests {
    private func disk(_ available: Int64, name: String = "Disk", total: Int64 = 500_000_000_000) -> DiskStatus {
        DiskStatus(name: name, total: total, available: available)
    }

    @Test func firstReadingSetsTheBaseline() {
        var tracker = DiskSpaceChangeTracker()
        #expect(tracker.record(disk(58_000_000_000)) == nil)
        #expect(tracker.baseline == 58_000_000_000)
    }

    @Test func reportsAtTheThresholdAndStartsOver() {
        var tracker = DiskSpaceChangeTracker()
        _ = tracker.record(disk(58_000_000_000))
        #expect(tracker.record(disk(58_049_999_999)) == nil) // 49.99 MB
        #expect(tracker.record(disk(58_050_000_000)) == 50_000_000) // exactly 50 MB
        #expect(tracker.record(disk(58_050_000_000)) == nil)
        #expect(tracker.record(disk(57_750_000_000)) == -300_000_000)
        #expect(tracker.record(disk(58_950_000_000)) == 1_200_000_000)
    }

    @Test func smallDriftsAddUp() {
        var tracker = DiskSpaceChangeTracker()
        _ = tracker.record(disk(10_000_000_000))
        #expect(tracker.record(disk(10_030_000_000)) == nil)
        #expect(tracker.record(disk(10_060_000_000)) == 60_000_000)
    }

    @Test func anotherVolumeStartsOverAndMissingReadingsChangeNothing() {
        var tracker = DiskSpaceChangeTracker()
        _ = tracker.record(disk(10_000_000_000))
        #expect(tracker.record(nil) == nil)
        #expect(tracker.baseline == 10_000_000_000)
        #expect(tracker.record(disk(90_000_000_000, name: "Other")) == nil)
        #expect(tracker.baseline == 90_000_000_000)
    }

    @Test func customThreshold() {
        var tracker = DiskSpaceChangeTracker(threshold: 1_000)
        _ = tracker.record(disk(5_000))
        #expect(tracker.record(disk(5_999)) == nil)
        #expect(tracker.record(disk(4_000)) == -1_000)
    }
}
