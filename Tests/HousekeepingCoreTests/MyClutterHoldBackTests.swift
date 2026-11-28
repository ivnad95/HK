import Foundation
import Testing
@testable import HousekeepingCore

/// Act-time safety net: the last remaining copy of a set never goes to the Trash.
@Suite("MyClutter hold-back")
struct MyClutterHoldBackTests {
    static func set(_ members: [String]) -> ClutterSet {
        ClutterSet(id: members.joined(), kind: .duplicates, category: "duplicates.documents", members: members,
                   newest: Date(), reclaimable: 0, title: "x")
    }

    @Test func survivorOnDiskLetsSelectedCopiesGo() {
        let sets = [Self.set(["/keep", "/a", "/b"])]
        let held = ClutterSelection.heldBack(selected: ["/a", "/b"], sets: sets, sizes: [:]) { _, _ in true }
        #expect(held.isEmpty)
    }

    @Test func missingKeeperHoldsBackTheWholeSelection() {
        let sets = [Self.set(["/keep", "/a", "/b"])]
        let held = ClutterSelection.heldBack(selected: ["/a", "/b"], sets: sets, sizes: [:]) { path, _ in path != "/keep" }
        #expect(held == ["/a", "/b"])
    }

    @Test func changedSizeCountsAsGone() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let keep = try fx.file("~/Desktop/keep.pdf", bytes: 5_000)
        let copy = try fx.file("~/Downloads/copy.pdf", bytes: 5_000)
        let sets = [Self.set([keep.path, copy.path])]
        let sizes = [keep.path: Int64(5_000), copy.path: Int64(5_000)]
        #expect(ClutterSelection.heldBack(selected: [copy.path], sets: sets, sizes: sizes).isEmpty)
        try Data(repeating: 1, count: 10).write(to: keep) // the keeper was overwritten after the scan
        #expect(ClutterSelection.heldBack(selected: [copy.path], sets: sets, sizes: sizes) == [copy.path])
        try FileManager.default.moveItem(at: keep, to: fx.resolve("~/Desktop/renamed.pdf")) // …or moved away
        #expect(ClutterSelection.heldBack(selected: [copy.path], sets: sets, sizes: sizes) == [copy.path])
    }

    /// M22 D1: the Downloads lens lists plain folders; ticking one that holds the kept copy, with the other copy
    /// preselected, would take both. My Clutter's hold-back (the shared item-level rule) keeps both.
    @Test func aTickedFolderHoldingTheKeptCopyStays() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let kept = try fx.file("~/Downloads/Export/scan.bin", contents: ClutterTest.random(64_000))
        try ClutterTest.setDates(kept, created: ClutterTest.daysAgo(10))
        let copy = try fx.file("~/Desktop/scan.bin", contents: Data(contentsOf: kept))
        let report = await ClutterTest.scanner(fx).scan()
        let listed = report.result.allItems
        let preselected = try #require(listed.first { $0.id == copy.path && $0.selected })
        let folder = try #require(listed.first { $0.title == "Export" && $0.isDirectory && $0.canTrash })
        // The set-only rule My Clutter used before M22 doesn't look inside folders, so it let both go.
        let sizes = Dictionary(listed.map { ($0.id, $0.logicalSize) }) { first, _ in first }
        #expect(ClutterSelection.heldBack(selected: [preselected.id, folder.id], sets: report.sets, sizes: sizes).isEmpty)
        let held = SmartCareSelection.heldBack([preselected, folder], sets: report.sets, listed: listed)
        #expect(Set(held.map(\.id)) == [preselected.id, folder.id])
        #expect(SmartCareSelection.heldBack([preselected], sets: report.sets, listed: listed).isEmpty, "the copy alone may go")
    }

    @Test func unrelatedSetsAreIndependent() {
        let sets = [Self.set(["/k1", "/a"]), Self.set(["/k2", "/b"])]
        let held = ClutterSelection.heldBack(selected: ["/a", "/b"], sets: sets, sizes: [:]) { path, _ in path == "/k1" }
        #expect(held == ["/b"])
    }
}
