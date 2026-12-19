import Foundation
import Testing
@testable import HousekeepingCore

@Suite("CleanupReceipt")
struct CleanupReceiptTests {
    private func entry(_ path: String, bytes: Int64, batch: UUID) -> LedgerEntry {
        LedgerEntry(id: UUID(), batch: batch, date: Date(), module: .cleanup,
                    original: path, trashed: "/Users/x/.Trash/" + (path as NSString).lastPathComponent,
                    allowedRoot: "/Users/x/Library/Caches", bytes: bytes,
                    device: nil, inode: nil, volumeUUID: nil)
    }

    @Test func partialMoveReportsWhatStayed() {
        let batch = UUID()
        let selected = [
            CleanupReceipt.Line(path: "/Users/x/Library/Caches/a", bytes: 1_000),
            CleanupReceipt.Line(path: "/Users/x/Library/Caches/b", bytes: 9_000),
        ]
        let outcome = TrashOutcome(batch: batch,
                                   moved: [entry("/Users/x/Library/Caches/a", bytes: 1_000, batch: batch)],
                                   failures: [TrashFailure(path: "/Users/x/Library/Caches/b", reason: "in use")])
        let receipt = CleanupReceipt(selected: selected, outcome: outcome)
        #expect(receipt.selectedBytes == 10_000)
        #expect(receipt.movedBytes == 1_000)
        #expect(receipt.notMovedCount == 1)
        #expect(receipt.notMovedBytes == 9_000)
        #expect(receipt.fellShort)
    }

    @Test func sharedBytesComeOffTheEstimate() {
        let batch = UUID()
        let selected = [CleanupReceipt.Line(path: "/Users/x/Library/Caches/a", bytes: 8_000, sharedBytes: 3_000)]
        let outcome = TrashOutcome(batch: batch,
                                   moved: [entry("/Users/x/Library/Caches/a", bytes: 8_000, batch: batch)], failures: [])
        let receipt = CleanupReceipt(selected: selected, outcome: outcome)
        #expect(receipt.sharedBytes == 3_000)
        #expect(receipt.estimatedReclaimBytes == 5_000)
    }

    @Test func nestedSelectionIsCountedOnce() {
        let batch = UUID()
        let selected = [
            CleanupReceipt.Line(path: "/Users/x/Library/Caches/app", bytes: 5_000),
            CleanupReceipt.Line(path: "/Users/x/Library/Caches/app/sub", bytes: 2_000),
        ]
        let outcome = TrashOutcome(batch: batch,
                                   moved: [entry("/Users/x/Library/Caches/app", bytes: 5_000, batch: batch)], failures: [])
        let receipt = CleanupReceipt(selected: selected, outcome: outcome)
        #expect(receipt.selectedCount == 1)
        #expect(receipt.selectedBytes == 5_000)
        #expect(!receipt.fellShort)
    }

    @Test func sharedNeverExceedsMovedAndEstimateNeverNegative() {
        let batch = UUID()
        let selected = [CleanupReceipt.Line(path: "/Users/x/Library/Caches/a", bytes: 1_000, sharedBytes: 9_000)]
        let outcome = TrashOutcome(batch: batch,
                                   moved: [entry("/Users/x/Library/Caches/a", bytes: 1_000, batch: batch)], failures: [])
        let receipt = CleanupReceipt(selected: selected, outcome: outcome)
        #expect(receipt.sharedBytes == 1_000)
        #expect(receipt.estimatedReclaimBytes == 0)
    }
}
