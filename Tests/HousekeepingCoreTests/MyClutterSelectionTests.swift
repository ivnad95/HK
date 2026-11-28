import Foundation
import Testing
@testable import HousekeepingCore

@Suite("MyClutter selection")
struct MyClutterSelectionTests {
    static func set(_ id: String, _ members: [String], kind: ClutterSet.Kind = .duplicates) -> ClutterSet {
        ClutterSet(id: id, kind: kind, category: "dupes.other", members: members, newest: Date(), reclaimable: 0, title: id)
    }

    let sets = [set("s1", ["a", "b", "c"]), set("s2", ["d", "e"])]

    @Test func selectAllLeavesTheKeeperOfEverySet() {
        let all: Set<String> = ["a", "b", "c", "d", "e", "loose"]
        let result = ClutterSelection.constrain(old: [], proposed: all, sets: sets)
        #expect(result == ["b", "c", "e", "loose"])
    }

    @Test func clickingTheLastUnselectedCopyIsRefused() {
        let old: Set<String> = ["b", "c"]
        #expect(ClutterSelection.constrain(old: old, proposed: old.union(["a"]), sets: sets) == old)
        // After the user swaps which copy to keep, the new last copy is refused instead.
        let swapped: Set<String> = ["a", "c"]
        #expect(ClutterSelection.constrain(old: swapped, proposed: swapped.union(["b"]), sets: sets) == swapped)
    }

    @Test func deselectingIsAlwaysAllowed() {
        let old: Set<String> = ["b", "c", "e"]
        #expect(ClutterSelection.constrain(old: old, proposed: ["c"], sets: sets) == ["c"])
    }

    @Test func membersAlreadyTrashedDontCount() {
        // b and c were moved to the Trash: a is the last copy and can't be selected.
        let present: Set<String> = ["a", "d", "e"]
        #expect(ClutterSelection.constrain(old: [], proposed: ["a"], sets: sets, present: present).isEmpty)
    }

    @Test func overlappingSetsShareIDs() {
        // "a" is in a duplicate set and in a similar-images group; selecting it in one counts in both.
        let overlapping = sets + [Self.set("g1", ["f", "a"], kind: .similarImages)]
        let result = ClutterSelection.constrain(old: [], proposed: ["a", "b", "c", "d", "e", "f"], sets: overlapping)
        #expect(ClutterSelection.keepsOneOfEach(result, sets: overlapping))
        #expect(!result.contains("a"))
    }

    @Test func randomSelectionsNeverEmptyASet() {
        let ids = ["a", "b", "c", "d", "e", "f", "g"]
        let overlapping = sets + [Self.set("g1", ["f", "a", "g"], kind: .similarImages), Self.set("g2", ["g", "d"])]
        var generator = SystemRandomNumberGenerator()
        var selection: Set<String> = []
        for _ in 0..<2_000 {
            var proposed = selection
            switch Int.random(in: 0..<4, using: &generator) {
            case 0: proposed = Set(ids) // Select All
            case 1: proposed = []
            default:
                let id = ids.randomElement(using: &generator)!
                if proposed.contains(id) { proposed.remove(id) } else { proposed.insert(id) }
            }
            selection = ClutterSelection.constrain(old: selection, proposed: proposed, sets: overlapping)
            #expect(ClutterSelection.keepsOneOfEach(selection, sets: overlapping))
        }
    }

    @Test func scannedSetsCantBeFullySelected() async throws {
        let fx = try Fixture()
        defer { fx.remove() }
        let data = ClutterTest.random(60_000)
        for path in ["~/Desktop/a.bin", "~/Downloads/a.bin", "~/Pictures/a.bin", "~/Documents/a.bin"] {
            try fx.file(path, contents: data)
        }
        let report = await ClutterTest.scanner(fx).scan()
        let ids = Set(report.result.allItems.filter(\.canTrash).map(\.id))
        #expect(ids.count == 4)
        let selected = ClutterSelection.constrain(old: [], proposed: ids, sets: report.sets)
        #expect(selected.count == 3)
        #expect(!selected.contains(report.duplicateSets[0].keeper))
        let recommended = Set(report.result.allItems.filter(\.selected).map(\.id))
        #expect(ClutterSelection.keepsOneOfEach(recommended, sets: report.sets))
    }
}
