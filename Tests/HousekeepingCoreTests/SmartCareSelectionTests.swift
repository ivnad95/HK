import Foundation
import Testing
@testable import HousekeepingCore

@Suite("SmartCareSelection")
struct SmartCareSelectionTests {
    private func set(_ members: [URL]) -> ClutterSet {
        ClutterSet(id: "dupes:" + members[0].path, kind: .duplicates, category: "duplicates.dupes.other",
                   members: members.map(\.path), newest: Date(), reclaimable: 10, title: "a · 2 copies")
    }

    @Test func aCopyMayGoWhileAnotherStays() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let keeper = try fixture.file("~/Movies/a.mov", bytes: 10)
        let copy = try fixture.file("~/Desktop/a.mov", bytes: 10)
        let item = SmartCareTest.item(copy, root: fixture.home, size: 10)
        #expect(SmartCareSelection.heldBack([item], sets: [set([keeper, copy])]).isEmpty)
    }

    @Test func theLastCopyIsHeldBack() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let keeper = fixture.resolve("~/Movies/a.mov") // deleted elsewhere after the scan
        let copy = try fixture.file("~/Desktop/a.mov", bytes: 10)
        let item = SmartCareTest.item(copy, root: fixture.home, size: 10)
        #expect(SmartCareSelection.heldBack([item], sets: [set([keeper, copy])]).map(\.id) == [item.id])
    }

    @Test func aCopyInsideASelectedFolderCountsAsGoing() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let keeper = try fixture.file("~/Stuff/Old/a.mov", bytes: 10)
        let copy = try fixture.file("~/Desktop/a.mov", bytes: 10)
        let folder = SmartCareTest.item(fixture.resolve("~/Stuff/Old"), root: fixture.resolve("~/Stuff"), isDirectory: true)
        let item = SmartCareTest.item(copy, root: fixture.home, size: 10)
        let held = SmartCareSelection.heldBack([item, folder], sets: [set([keeper, copy])])
        // Moving both would take every copy: the copy and the folder holding the keeper both stay.
        #expect(Set(held.map(\.id)) == [item.id, folder.id])
        // Without the copy, the folder (and the keeper in it) may go: the copy stays on disk.
        #expect(SmartCareSelection.heldBack([folder], sets: [set([keeper, copy])]).isEmpty)
    }

    /// M22 D1: with the listed sizes, a kept copy overwritten after the scan no longer counts as a copy.
    @Test func anOverwrittenKeptCopyCountsAsGone() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let keeper = try fixture.file("~/Movies/a.mov", bytes: 10)
        let copy = try fixture.file("~/Desktop/a.mov", bytes: 10)
        let listed = [SmartCareTest.item(keeper, root: fixture.home, size: 10), SmartCareTest.item(copy, root: fixture.home, size: 10)]
        #expect(SmartCareSelection.heldBack([listed[1]], sets: [set([keeper, copy])], listed: listed).isEmpty)
        try Data(repeating: 1, count: 3).write(to: keeper)
        #expect(SmartCareSelection.heldBack([listed[1]], sets: [set([keeper, copy])], listed: listed).map(\.id) == [listed[1].id])
    }

    @Test func constraintNeverSelectsEveryCopy() throws {
        let sets = [ClutterSet(id: "s", kind: .duplicates, category: "c", members: ["/k", "/c"], newest: Date(),
                               reclaimable: 1, title: "t")]
        let allowed = ClutterSelection.constrain(old: ["/c"], proposed: ["/c", "/k"], sets: sets, present: ["/k", "/c"])
        #expect(allowed == ["/c"])
    }
}
