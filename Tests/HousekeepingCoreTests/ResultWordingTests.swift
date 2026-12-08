import Foundation
import Testing
@testable import HousekeepingCore

@Suite("ResultWording")
struct ResultWordingTests {
    @Test("Undo never says 'Put back 0 items'")
    func putBackTitle() {
        #expect(ResultWording.putBackTitle(restored: 0) == "Nothing was put back")
        #expect(ResultWording.putBackTitle(restored: 1) == "Put back 1 item")
        #expect(ResultWording.putBackTitle(restored: 3) == "Put back 3 items")
    }

    @Test("Every Undo result says what happened and, after a failure, what to do next")
    func putBackDetail() {
        let bin = TrashWording.name
        #expect(ResultWording.putBackDetail(restored: 2, failed: 0) == "Everything is back where it was.")
        #expect(ResultWording.putBackDetail(restored: 2, failed: 0, allBack: "Back on the map.") == "Back on the map.")
        #expect(ResultWording.putBackDetail(restored: 2, failed: 1).hasPrefix("Some items couldn't be put back."))
        #expect(ResultWording.putBackDetail(restored: 0, failed: 1).hasPrefix("Nothing could be put back."))
        for (restored, failed) in [(2, 1), (0, 1)] {
            #expect(ResultWording.putBackDetail(restored: restored, failed: failed).contains("open the \(bin)"))
        }
        #expect(ResultWording.putBackDetail(restored: 0, failed: 0).contains("nothing to put back"))
    }

    @Test("A move that moved nothing says nothing changed and why")
    func nothingMoved() {
        #expect(ResultWording.nothingMovedDetail(failed: 2).contains("nothing changed"))
        #expect(ResultWording.nothingMovedDetail(failed: 2).contains("says why"))
        #expect(ResultWording.nothingMovedDetail(failed: 0).contains("scan again"))
    }
}
