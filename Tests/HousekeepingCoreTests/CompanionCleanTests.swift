import Foundation
import Testing
@testable import HousekeepingCore

/// Records what it was asked to move; never touches the file system.
final class StubCompanionTrash: CompanionTrashing, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var moveCalls: [(requests: [TrashRequest], module: ModuleID)] = []
    private(set) var undoCalls: [UUID] = []
    let batch = UUID()

    func moveBatchToTrash(_ requests: [TrashRequest], module: ModuleID) -> TrashOutcome {
        lock.withLock { moveCalls.append((requests, module)) }
        let moved = requests.map { request in
            LedgerEntry(id: UUID(), batch: batch, date: Date(), module: module, original: request.url.path,
                        trashed: "/stub/.Trash/" + request.url.lastPathComponent, allowedRoot: request.allowedRoot.path,
                        bytes: 1_000)
        }
        return TrashOutcome(batch: batch, moved: moved, failures: [])
    }

    func undoBatch(_ batch: UUID) -> UndoOutcome {
        lock.withLock { undoCalls.append(batch) }
        return UndoOutcome(restored: [], failures: [TrashFailure(path: "/x/a", reason: "It's no longer in the Trash.")])
    }
}

@Suite("Companion quick clean")
struct CompanionCleanTests {
    static let group = CategoryGroup(id: "junk", title: "Junk", symbol: "trash", summary: "")

    static func info(_ id: String, actionable: Bool = true) -> CategoryInfo {
        CategoryInfo(id: id, group: group, title: id.capitalized, symbol: "folder", explanation: "", actionable: actionable)
    }

    static func item(_ name: String, category: String, risk: Risk, bytes: Int64, canTrash: Bool = true,
                     selected: Bool? = nil) -> ScanItem {
        var item = ScanItem(url: URL(fileURLWithPath: "/fx/\(category)/\(name)"), allowedRoot: URL(fileURLWithPath: "/fx/\(category)"),
                            allocatedSize: bytes, logicalSize: bytes, category: category, risk: risk, isDirectory: true,
                            canTrash: canTrash)
        if let selected { item.selected = selected }
        return item
    }

    /// Safe+selected items in caches and logs; review, unselected, list-only and duplicate items around them.
    static func result(needsAccess: Bool = false) -> ModuleResult {
        ModuleResult(module: .cleanup, categories: [
            CategoryResult(info: info("caches"), items: [
                item("big-cache", category: "caches", risk: .safe, bytes: 5_000),
                item("apple-cache", category: "caches", risk: .review, bytes: 9_000),
                item("unselected", category: "caches", risk: .safe, bytes: 7_000, selected: false),
                item("small-cache", category: "caches", risk: .safe, bytes: 1_000),
            ]),
            CategoryResult(info: info("logs"), items: [item("app-log", category: "logs", risk: .safe, bytes: 8_000)]),
            CategoryResult(info: info("trash", actionable: false), items: [
                item("home-trash", category: "trash", risk: .review, bytes: 50_000, canTrash: false),
                item("odd", category: "trash", risk: .safe, bytes: 3_000, canTrash: false),
            ]),
            CategoryResult(info: info("again"), items: [item("big-cache", category: "caches", risk: .safe, bytes: 5_000)]),
            CategoryResult(info: info("mail"), needsPermission: needsAccess ? .fullDiskAccess : nil),
        ], startedAt: Date(), finishedAt: Date())
    }

    @Test func planTakesOnlySafeSelectedMovableItemsOnce() {
        let plan = QuickCleanPlan(result: Self.result())
        #expect(Set(plan.items.map(\.title)) == ["big-cache", "small-cache", "app-log"])
        #expect(plan.items.allSatisfy { $0.risk == .safe && $0.selected && $0.canTrash })
        #expect(plan.count == 3 && plan.bytes == 14_000)
        #expect(plan.categories.map(\.id) == ["logs", "caches"]) // largest first; "again" was a duplicate
        #expect(plan.categories.map(\.bytes) == [8_000, 6_000])
        #expect(plan.top(1).map(\.id) == ["logs"])
        #expect(!plan.needsAccess)
        #expect(QuickCleanPlan(result: Self.result(needsAccess: true)).needsAccess)
    }

    @Test func nothingMovesWithoutTheConfirmationStep() {
        var clean = QuickClean()
        let step1 = clean.confirm()
        #expect(step1 == nil) // idle
        let step2 = clean.startScan()
        #expect(step2)
        let step3 = clean.startScan()
        #expect(!step3)     // already scanning
        let step4 = clean.confirm()
        #expect(step4 == nil)
        clean.finishScan(Self.result())
        guard case .found = clean.phase else { Issue.record("expected found, got \(clean.phase)"); return }
        let step5 = clean.confirm()
        #expect(step5 == nil) // found but not confirming
        let step6 = clean.requestConfirmation()
        #expect(step6)
        let step7 = clean.startScan()
        #expect(!step7)     // a confirmation is open
        clean.cancelConfirmation()
        guard case .found = clean.phase else { Issue.record("cancel should go back to found"); return }
        let step8 = clean.confirm()
        #expect(step8 == nil)
        let step9 = clean.requestConfirmation()
        #expect(step9)
        let confirmed = clean.confirm()
        #expect(confirmed?.plan.count == 3)
        let step10 = clean.confirm()
        #expect(step10 == nil) // single use: now cleaning
        let step11 = clean.startScan()
        #expect(!step11)
    }

    @Test func emptyOrCancelledScansOfferNothingToConfirm() {
        var clean = QuickClean()
        clean.startScan()
        clean.finishScan(ModuleResult(module: .cleanup, categories: [], startedAt: Date(), finishedAt: Date()))
        let step12 = clean.requestConfirmation()
        #expect(!step12)
        let step13 = clean.confirm()
        #expect(step13 == nil)
        clean.startScan()
        clean.finishScan(ModuleResult(module: .cleanup, categories: [], startedAt: Date(), finishedAt: Date(), wasCancelled: true))
        #expect(clean.phase == .idle)
    }

    @Test func confirmedCleanPassesOnlySafeSelectedItemsAsCleanupAndRecordsHistory() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let history = HistoryStore(roots: fx.roots)
        let stub = StubCompanionTrash()
        var clean = QuickClean()
        clean.startScan()
        clean.finishScan(Self.result())
        clean.requestConfirmation()
        let confirmedValue = clean.confirm()
        let confirmed = try #require(confirmedValue)

        let outcome = QuickCleanAction.perform(confirmed, trash: stub, history: history)
        #expect(stub.moveCalls.count == 1)
        let call = try #require(stub.moveCalls.first)
        #expect(call.module == .cleanup)
        #expect(Set(call.requests.map(\.url.lastPathComponent)) == ["big-cache", "small-cache", "app-log"])
        #expect(call.requests.allSatisfy { $0.url.deletingLastPathComponent().path == $0.allowedRoot.path })
        let entry = try #require(history.all.last)
        #expect(entry.module == .cleanup && entry.action == "Moved to Trash")
        #expect(entry.batch == outcome.batch && entry.count == 3 && entry.bytes == 3_000)

        clean.finishCleaning(outcome)
        guard case .cleaned(let receipt) = clean.phase else { Issue.record("expected cleaned"); return }
        #expect(receipt.moved == 3 && receipt.bytes == 3_000 && receipt.batch == stub.batch)
        let undoingValue = clean.startUndo()
        let undoing = try #require(undoingValue)
        let step14 = clean.startUndo()
        #expect(step14 == nil)
        let undo = QuickCleanAction.undo(undoing, trash: stub, history: history)
        #expect(stub.undoCalls == [stub.batch])
        // The stub puts nothing back, so no "Put back · 0 items" line (M22 D11).
        #expect(history.all.last?.batch == stub.batch && history.all.last?.action == "Moved to Trash")
        clean.finishUndo(undo)
        guard case .restored(_, let restored, let failures) = clean.phase else { Issue.record("expected restored"); return }
        #expect(restored == 0 && failures.count == 1)
        clean.reset()
        #expect(clean.phase == .idle)
    }

    @Test func busyStepsCantBeReset() throws {
        var clean = QuickClean()
        clean.startScan()
        clean.reset()
        #expect(clean.phase == .scanning)
        clean.cancelScan()
        #expect(clean.phase == .idle)
    }
}

/// End to end on a fixture: real Cleanup scan → plan → confirm → `TrashService` → Undo. Moves fixture files into the
/// user's Trash and always puts them back, like `TrashServiceTests`.
@Suite("Companion quick clean round trip", .serialized)
struct CompanionCleanRoundTripTests {
    @Test func cleanAndUndoThroughTheTrashLedger() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        _ = try fx.plist("/Applications/Example.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.example.app", "CFBundleName": "Example"])
        try fx.file("~/Library/Caches/com.example.app/data.bin", bytes: 40_000)
        try fx.file("~/Library/Caches/com.apple.Safari/cache.db", bytes: 20_000)   // review: stays
        try fx.file("~/Library/Logs/Example/run.log", bytes: 8_000)
        try fx.file("~/.Trash/old.zip", bytes: 9_000)                              // list-only: stays
        try fx.file("~/.ollama/models/blobs/sha256-1", bytes: 30_000)              // review: stays
        try fx.file("/outside/huge.bin", bytes: 100_000)
        try fx.symlink("~/Library/Caches/escape", to: fx.resolve("/outside").path) // never followed or moved
        let pathGuard = PathGuardTests.makeGuard(fx)
        let trash = TrashService(pathGuard: pathGuard,
                                 ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json")))
        let history = HistoryStore(roots: fx.roots)

        var clean = QuickClean()
        clean.startScan()
        clean.finishScan(await CleanupScanner(roots: fx.roots, pathGuard: pathGuard).scan())
        guard case .found(let plan) = clean.phase else { Issue.record("expected found"); return }
        let paths = Set(plan.items.map { $0.url.path })
        #expect(paths.contains(fx.resolve("~/Library/Caches/com.example.app").path))
        #expect(paths.contains(fx.resolve("~/Library/Logs/Example").path))
        #expect(!paths.contains { $0.contains("com.apple.Safari") || $0.contains(".Trash") || $0.contains(".ollama") || $0.hasSuffix("escape") })

        let asked = clean.requestConfirmation()
        #expect(asked)
        let confirmedValue = clean.confirm()
        let confirmed = try #require(confirmedValue)
        let outcome = QuickCleanAction.perform(confirmed, trash: trash, history: history)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.moved.count == plan.count)
        #expect(!FileManager.default.fileExists(atPath: fx.resolve("~/Library/Caches/com.example.app").path))
        #expect(FileManager.default.fileExists(atPath: fx.resolve("~/Library/Caches/com.apple.Safari/cache.db").path))
        #expect(FileManager.default.fileExists(atPath: fx.resolve("/outside/huge.bin").path))
        #expect(trash.ledger.entries(inBatch: outcome.batch).count == plan.count)
        #expect(outcome.moved.allSatisfy { $0.module == .cleanup })

        clean.finishCleaning(outcome)
        let receiptValue = clean.startUndo()
        let receipt = try #require(receiptValue)
        let undo = QuickCleanAction.undo(receipt, trash: trash, history: history)
        #expect(undo.failures.isEmpty && undo.restored.count == plan.count)
        #expect(try Data(contentsOf: fx.resolve("~/Library/Caches/com.example.app/data.bin")).count == 40_000)
        #expect(trash.ledger.all.isEmpty)
        #expect(history.all.map(\.action) == ["Moved to Trash", "Put back from Trash"])
    }

    @Test func emptyHomeFindsNothingToClean() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("~/Library/Caches")
        var clean = QuickClean()
        clean.startScan()
        clean.finishScan(await CleanupScanner(roots: fx.roots, pathGuard: PathGuardTests.makeGuard(fx)).scan())
        guard case .found(let plan) = clean.phase else { Issue.record("expected found"); return }
        #expect(plan.isEmpty && plan.bytes == 0)
        let step16 = clean.requestConfirmation()
        #expect(!step16)
    }

    @Test func unreadableCachesAreReportedNotCleaned() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Caches/com.example.app/data.bin", bytes: 4_000)
        fx.lock(fx.resolve("~/Library/Caches"))
        let result = await CleanupScanner(roots: fx.roots, pathGuard: PathGuardTests.makeGuard(fx)).scan()
        let plan = QuickCleanPlan(result: result)
        #expect(plan.isEmpty)
        #expect(plan.needsAccess)
    }
}
