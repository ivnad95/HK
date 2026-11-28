import Foundation
import Testing
@testable import HousekeepingCore

/// Smart Care with the real module scanners against a fixture tree. Commands are stubbed.
@Suite("SmartCareFixture")
struct SmartCareFixtureTests {
    static func daysAgo(_ days: Double) -> Date { Date().addingTimeInterval(-days * 86_400) }

    /// A small Mac: one installed app, caches and logs of a removed tool (found by Cleanup and
    /// Leftovers), duplicate files, an installer that's also a duplicate, and a broken launch agent.
    static func makeMac(_ f: Fixture) throws {
        let app = "/Applications/Marble.app/Contents"
        _ = try f.plist("\(app)/Info.plist", ["CFBundleIdentifier": "com.marble.browser", "CFBundleName": "Marble"])
        try f.file("~/Library/Caches/com.marble.browser/Cache/f1", bytes: 8_000)
        try f.file("~/Library/Caches/com.gone.tool/updates/u.zip", bytes: 6_000)
        try f.file("~/Library/Logs/com.gone.tool/run.log", bytes: 2_000)
        _ = try f.plist("~/Library/LaunchAgents/com.gone.tool.agent.plist",
                        ["Label": "com.gone.tool.agent", "Program": "/Applications/GoneTool.app/Contents/MacOS/agent"])
        let movie = try f.file("~/Movies/clip.mov", contents: ClutterTest.random(5_000))
        let movieCopy = try f.file("~/Desktop/clip copy.mov", contents: try Data(contentsOf: movie))
        let image = try f.file("~/Desktop/Tool.dmg", contents: ClutterTest.random(3_000))
        let imageCopy = try f.file("~/Downloads/Tool.dmg", contents: try Data(contentsOf: image))
        try ClutterTest.setDates(movie, created: daysAgo(300))
        try ClutterTest.setDates(movieCopy, created: daysAgo(10))
        try ClutterTest.setDates(image, created: daysAgo(200))
        try ClutterTest.setDates(imageCopy, created: daysAgo(30))
    }

    static func orchestrator(_ f: Fixture, parts: Set<SmartCarePart> = Set(SmartCarePart.allCases)) -> SmartCareOrchestrator {
        var options = ClutterOptions.duplicatesOnly
        options.duplicateMinimum = 1
        let runner = RecordingCommandRunner()
        return SmartCareOrchestrator(parts: parts, sources: .live(roots: f.roots, commands: runner, reader: runner,
                                                                  duplicateOptions: options))
    }

    @Test func modulesAreCombinedIntoOneReview() async throws {
        let f = try Fixture()
        defer { f.remove() }
        try Self.makeMac(f)
        let report = await Self.orchestrator(f).scan()
        let result = report.result
        #expect(report.summaries.map(\.part) == SmartCarePart.allCases)
        #expect(report.partsNeedingAccess.isEmpty)

        // Each location once: the removed tool's cache and logs, and the installer that is also a duplicate.
        let paths = result.allItems.map { PathUtils.location($0.url.path) ?? $0.url.path }
        #expect(paths.count == Set(paths).count)
        #expect(report.merged >= 3)
        #expect(result.totalSize == result.allItems.reduce(0) { $0 + $1.allocatedSize })

        func item(_ name: String) -> ScanItem? { result.allItems.first { $0.url.lastPathComponent == name } }
        let goneCache = try #require(item("com.gone.tool"))
        #expect(goneCache.category.hasPrefix("cleanup.") && goneCache.risk == .review && !goneCache.selected)
        #expect(try #require(item("com.marble.browser")).selected)
        #expect(try #require(item("clip copy.mov")).selected)
        #expect(!(try #require(item("clip.mov")).selected)) // the oldest copy is kept
        let installer = try #require(result.allItems.first { $0.url.path.hasSuffix("/Downloads/Tool.dmg") })
        #expect(installer.category.hasPrefix("duplicates.") && !installer.selected)

        // Duplicate sets refer to items that exist in the combined review.
        let ids = Set(result.allItems.map(\.id))
        #expect(report.sets.count == 2)
        #expect(report.sets.allSatisfy { $0.members.allSatisfy(ids.contains) })

        // Insights: no browsers here; the agent whose app is gone is broken.
        #expect(report.privacy == PrivacyInsight())
        #expect(report.startup?.broken == 1 && report.startup?.attention == 1)
        #expect(result.categories.allSatisfy { !$0.id.hasPrefix("privacy.") && !$0.id.hasPrefix("startup.") })
    }

    @Test func scanningChangesNothing() async throws {
        let f = try Fixture()
        defer { f.remove() }
        try Self.makeMac(f)
        let before = try Self.snapshot(f.root)
        _ = await Self.orchestrator(f).scan()
        #expect(try Self.snapshot(f.root) == before)
    }

    @Test func unreadableFoldersSurfaceAsAccessNeeds() async throws {
        let f = try Fixture()
        defer { f.remove() }
        try Self.makeMac(f)
        f.lock(f.resolve("~/Library/Logs"))
        let report = await Self.orchestrator(f).scan()
        #expect(report.partsNeedingAccess.contains(.cleanup))
        #expect(report.result.categories.contains { $0.needsPermission == .fullDiskAccess })
        #expect(report.summaries.count == SmartCarePart.allCases.count) // every part still finished
        #expect(report.result.allItems.contains { $0.url.lastPathComponent == "com.marble.browser" })
    }

    @Test func anEmptyHomeFindsNothing() async throws {
        let f = try Fixture()
        defer { f.remove() }
        try f.dir("~")
        let report = await Self.orchestrator(f).scan()
        #expect(report.result.totalSize == 0)
        #expect(report.result.allItems.isEmpty)
        #expect(report.partsNeedingAccess.isEmpty)
        #expect(report.startup == StartupInsight())
    }

    @Test func combinedTrashAndUndoRoundTrip() async throws {
        let f = try Fixture()
        defer { f.remove() }
        try Self.makeMac(f)
        let report = await Self.orchestrator(f, parts: [.cleanup, .duplicates, .leftovers]).scan()
        let selected = report.result.allItems.filter(\.selected)
        #expect(selected.count >= 2)
        #expect(SmartCareSelection.heldBack(selected, sets: report.sets).isEmpty)
        let before = try Self.snapshot(f.root)
        let trash = TrashService(roots: f.roots)
        let moved = trash.moveToTrash(selected.map { TrashRequest(url: $0.url, allowedRoot: $0.allowedRoot) },
                                      module: .smartCare)
        #expect(moved.failures.isEmpty)
        #expect(moved.moved.count == selected.count)
        #expect(moved.bytesFreed == selected.reduce(0) { $0 + $1.allocatedSize })
        for item in selected { #expect(PathUtils.lstatError(item.url.path) == ENOENT) }

        let undo = trash.undo(batch: moved.batch)
        #expect(undo.failures.isEmpty && undo.restored.count == selected.count)
        #expect(trash.ledger.all.isEmpty)
        #expect(try Self.snapshot(f.root).filter { !$0.key.contains("/Housekeeping/") }
                == before.filter { !$0.key.contains("/Housekeeping/") })
    }

    /// Path → (size, modification time) for every file, skipping the app's own data folder.
    static func snapshot(_ root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
        while let url = enumerator?.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey])
            if values.isDirectory == true { continue }
            result[url.path] = "\(values.fileSize ?? -1)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }
        return result
    }
}
