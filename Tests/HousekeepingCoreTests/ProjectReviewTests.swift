import Foundation
import Testing
@testable import HousekeepingCore

/// WP4: Free project-grouped review inside Cleanup (`ProjectReviewIndex`, `projectDependencies`, `xcodeBuildData`).
@Suite("ProjectReview", .serialized)
struct ProjectReviewTests {
    @Test func nestedReposStopDescentAndMergeMatchedXcodeBuildData() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try CleanupProjectTests.node(fx, "~/Developer/outer")
        try CleanupProjectTests.node(fx, "~/Developer/outer/packages/inner")
        try fx.dir("~/Developer/outer/Outer.xcodeproj")
        _ = try fx.plist("~/Library/Developer/Xcode/DerivedData/Outer-abc/info.plist", [
            "WorkspacePath": fx.resolve("~/Developer/outer/Outer.xcodeproj").path,
            "LastAccessedDate": CleanupDeveloperTests.daysAgo(90),
        ])
        try fx.file("~/Library/Developer/Xcode/DerivedData/Outer-abc/Build/x.o", bytes: 15_000)
        try CleanupProjectTests.ageTree(fx, "~/Developer/outer", days: 90)
        try CleanupProjectTests.ageTree(fx, "~/Library/Developer/Xcode/DerivedData/Outer-abc", days: 90)

        let result = await CleanupDeveloperTests.scan(fx)
        let deps = try CleanupDeveloperTests.category(result, CleanupCatalog.projectDependencies)
        let xcode = try CleanupDeveloperTests.category(result, CleanupCatalog.xcodeBuildData)

        let outerNM = try #require(deps.items.first { $0.url.path == fx.resolve("~/Developer/outer/node_modules").path })
        #expect(outerNM.project == fx.resolve("~/Developer/outer").path)
        #expect(outerNM.rebuildHint == "Rebuilds with npm/pnpm/yarn/bun install")
        #expect(!deps.items.contains { $0.url.path.contains("packages/inner") })

        let derived = try #require(xcode.items.first {
            $0.url.path == fx.resolve("~/Library/Developer/Xcode/DerivedData/Outer-abc").path
        })
        #expect(derived.rebuildHint == "Xcode rebuilds on next build")

        let index = ProjectReviewIndex(items: deps.items + xcode.items)
        #expect(index.groups.count == 1)
        let group = try #require(index.groups.first)
        #expect(group.id == ProjectReviewIndex.canonicalProjectRoot(fx.resolve("~/Developer/outer").path))
        #expect(group.name == "outer")
        #expect(group.items.count == 2)
        #expect(group.items[0].allocatedSize >= group.items[1].allocatedSize)
        #expect(group.totalBytes == outerNM.allocatedSize + derived.allocatedSize)
        #expect(group.selectedBytes == group.totalBytes)
        #expect(!group.isActiveWork)
    }

    @Test func untrackedUserDirectoriesAreNeverListedWhileReconstructibleKindsAre() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Developer/rusty/Cargo.toml")
        try fx.file("~/Developer/rusty/target/CACHEDIR.TAG")
        try fx.file("~/Developer/rusty/target/debug/app", bytes: 12_000)

        try fx.file("~/Developer/user-output/package.json")
        try fx.file("~/Developer/user-output/package-lock.json")
        try fx.file("~/Developer/user-output/dist/app.js", bytes: 12_000)
        try fx.file("~/Developer/user-output/out/bundle.js", bytes: 12_000)
        try fx.file("~/Developer/user-output/build/assets.png", bytes: 12_000)
        try fx.file("~/Developer/user-output/coverage/lcov.info", bytes: 12_000)
        try fx.file("~/Developer/user-output/Saved/save.dat", bytes: 12_000)

        try fx.file("~/Developer/cmake/CMakeLists.txt")
        try fx.file("~/Developer/cmake/build/CMakeCache.txt", bytes: 12_000)

        for path in ["~/Developer/rusty", "~/Developer/user-output", "~/Developer/cmake"] {
            try CleanupProjectTests.ageTree(fx, path, days: 90)
        }

        let deps = try CleanupDeveloperTests.category(await CleanupDeveloperTests.scan(fx), CleanupCatalog.projectDependencies)
        let paths = Set(deps.items.map(\.url.path))
        #expect(paths == [
            fx.resolve("~/Developer/rusty/target").path,
            fx.resolve("~/Developer/cmake/build").path,
        ])
        let rusty = try #require(deps.items.first { $0.url.path == fx.resolve("~/Developer/rusty/target").path })
        #expect(rusty.risk == .safe && rusty.selected && rusty.rebuildHint == "Rebuilds with cargo build")

        let cmake = try #require(deps.items.first { $0.url.path == fx.resolve("~/Developer/cmake/build").path })
        #expect(cmake.risk == .review && !cmake.selected && cmake.rebuildHint == "Rebuilds with cmake --build")

        let index = ProjectReviewIndex(items: deps.items)
        let cmakeGroup = try #require(index.groups.first { $0.name == "cmake" })
        #expect(cmakeGroup.selectedBytes == 0)
    }

    @Test func unreadableChmod000FoldersAreSkippedAndCounted() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try CleanupProjectTests.node(fx, "~/Developer/good")
        let lockedProject = try fx.dir("~/Developer/locked-project")
        try fx.file("~/Developer/locked-project/package.json")
        try fx.file("~/Developer/locked-project/package-lock.json")
        try fx.file("~/Developer/locked-project/node_modules/.package-lock.json", bytes: 5_000)
        fx.lock(lockedProject)

        try fx.file("~/Developer/locked-deps/package.json")
        try fx.file("~/Developer/locked-deps/package-lock.json")
        let lockedDeps = try fx.dir("~/Developer/locked-deps/node_modules")
        try fx.file("~/Developer/locked-deps/node_modules/.package-lock.json", bytes: 5_000)
        fx.lock(lockedDeps)

        try CleanupProjectTests.node(fx, "~/Developer/partial")
        let lockedSub = try fx.dir("~/Developer/partial/node_modules/locked-sub")
        try fx.file("~/Developer/partial/node_modules/locked-sub/a.js", bytes: 5_000)
        fx.lock(lockedSub)

        try CleanupProjectTests.ageTree(fx, "~/Developer/good", days: 90)
        try CleanupProjectTests.ageTree(fx, "~/Developer/partial", days: 90)

        let deps = try CleanupDeveloperTests.category(await CleanupDeveloperTests.scan(fx), CleanupCatalog.projectDependencies)
        #expect(deps.unreadableCount >= 3)
        #expect(!deps.items.contains { $0.url.path.contains("locked-project") || $0.url.path.contains("locked-deps") })
        #expect(deps.items.contains { $0.url.path == fx.resolve("~/Developer/good/node_modules").path })
        #expect(deps.items.contains { $0.url.path == fx.resolve("~/Developer/partial/node_modules").path })
    }

    @Test func overlappingProjectFoldersAreDeduplicated() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Developer/app/Package.swift")
        try fx.file("~/Developer/app/.build/workspace-state.json")
        try fx.file("~/Developer/app/.build/debug/App", bytes: 20_000)
        try CleanupProjectTests.ageTree(fx, "~/Developer/app", days: 90)

        var settings = CleanupSettings()
        settings.projectFolders = [
            fx.resolve("~/Developer").path,
            fx.resolve("~/Developer/app").path,
            fx.resolve("~/Developer/app").path + "/",
        ]
        let options = CleanupOptions(now: CleanupDeveloperTests.now, settings: settings)
        let deps = try CleanupDeveloperTests.category(await CleanupDeveloperTests.scan(fx, options: options),
                                                      CleanupCatalog.projectDependencies)
        #expect(deps.items.count == 1)
        let item = try #require(deps.items.first)
        #expect(item.rebuildHint == "Rebuilds with swift build")

        // Also verify ProjectReviewIndex deduplicates duplicate items passed directly.
        let index = ProjectReviewIndex(items: [item, item])
        #expect(index.groups.count == 1)
        #expect(index.groups[0].items.count == 1)
        #expect(index.groups[0].totalBytes == item.allocatedSize)
    }

    @Test func symlinksAreNeverFollowedOrListed() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try CleanupProjectTests.node(fx, "/outside/secret")
        try CleanupProjectTests.ageTree(fx, "/outside/secret", days: 90)

        try fx.symlink("~/Developer/linked-project", to: fx.resolve("/outside/secret").path)
        try fx.file("~/Developer/real-project/package.json")
        try fx.file("~/Developer/real-project/package-lock.json")
        try fx.symlink("~/Developer/real-project/node_modules", to: fx.resolve("/outside/secret/node_modules").path)
        try CleanupProjectTests.ageTree(fx, "~/Developer/real-project", days: 90)

        try fx.dir("~/Library/Developer/Xcode/DerivedData")
        try fx.symlink("~/Library/Developer/Xcode/DerivedData/Linked-abc", to: fx.resolve("/outside/secret").path)

        let result = await CleanupDeveloperTests.scan(fx)
        let deps = try CleanupDeveloperTests.category(result, CleanupCatalog.projectDependencies)
        let xcode = try CleanupDeveloperTests.category(result, CleanupCatalog.xcodeBuildData)
        #expect(deps.items.isEmpty)
        #expect(xcode.items.isEmpty)

        // Direct ProjectReviewIndex call also rejects symlinked candidates.
        var synthetic = ScanItem(url: fx.resolve("~/Developer/real-project/node_modules"),
                                 allowedRoot: fx.resolve("~/Developer/real-project"),
                                 allocatedSize: 10_000, logicalSize: 10_000,
                                 category: CleanupCatalog.projectDependencies.id,
                                 risk: .safe, isDirectory: true, canTrash: true)
        synthetic.project = fx.resolve("~/Developer/real-project").path
        #expect(ProjectReviewIndex(items: [synthetic]).groups.isEmpty)
    }

    @Test func activeWorkInProgressProjectsStayUnselectedAndHeldBack() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try CleanupProjectTests.node(fx, "~/Developer/active-app")
        try CleanupProjectTests.node(fx, "~/Developer/idle-app")
        try fx.dir("~/Developer/active-app/Active.xcodeproj")
        _ = try fx.plist("~/Library/Developer/Xcode/DerivedData/Active-abc/info.plist", [
            "WorkspacePath": fx.resolve("~/Developer/active-app/Active.xcodeproj").path,
            "LastAccessedDate": CleanupDeveloperTests.daysAgo(90),
        ])
        try fx.file("~/Library/Developer/Xcode/DerivedData/Active-abc/Build/x.o", bytes: 9_000)
        for path in ["~/Developer/active-app", "~/Developer/idle-app", "~/Library/Developer/Xcode/DerivedData/Active-abc"] {
            try CleanupProjectTests.ageTree(fx, path, days: 90)
        }

        let work = WorkSignals(workplaces: [
            .init(path: fx.resolve("~/Developer/active-app").path, reason: "Open in Cursor"),
        ])
        let result = await CleanupDeveloperTests.scan(fx, options: CleanupOptions(now: CleanupDeveloperTests.now, work: work))
        let deps = try CleanupDeveloperTests.category(result, CleanupCatalog.projectDependencies)
        let xcode = try CleanupDeveloperTests.category(result, CleanupCatalog.xcodeBuildData)

        let activeNM = try #require(deps.items.first { $0.url.path == fx.resolve("~/Developer/active-app/node_modules").path })
        let activeDD = try #require(xcode.items.first {
            $0.url.path == fx.resolve("~/Library/Developer/Xcode/DerivedData/Active-abc").path
        })
        let idleNM = try #require(deps.items.first { $0.url.path == fx.resolve("~/Developer/idle-app/node_modules").path })
        #expect(activeNM.risk == .review && !activeNM.selected)
        #expect(activeDD.risk == .review && !activeDD.selected)
        #expect(idleNM.risk == .safe && idleNM.selected)

        let index = ProjectReviewIndex(items: deps.items + xcode.items, work: work)
        let activeGroup = try #require(index.groups.first { $0.name == "active-app" })
        let idleGroup = try #require(index.groups.first { $0.name == "idle-app" })
        #expect(activeGroup.isActiveWork && activeGroup.selectedBytes == 0)
        #expect(!idleGroup.isActiveWork && idleGroup.selectedBytes == idleNM.allocatedSize)

        let held = InUse.heldBack([activeNM, activeDD, idleNM], openApps: [], work: work, open: OpenFileSet())
        #expect(Set(held.map(\.item.id)) == [activeNM.id, activeDD.id])
        #expect(held.allSatisfy { $0.reason == "Open in Cursor, so this was left in place. Close it and try again." })
    }

    @Test func vanishedOrChangedArtifactFailsCleanlyWhileRemainingMovesAndUndoes() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try CleanupProjectTests.node(fx, "~/Developer/vanished")
        try CleanupProjectTests.node(fx, "~/Developer/kept")
        try CleanupProjectTests.ageTree(fx, "~/Developer/vanished", days: 90)
        try CleanupProjectTests.ageTree(fx, "~/Developer/kept", days: 90)

        let deps = try CleanupDeveloperTests.category(await CleanupDeveloperTests.scan(fx), CleanupCatalog.projectDependencies)
        let vanished = try #require(deps.items.first { $0.url.path == fx.resolve("~/Developer/vanished/node_modules").path })
        let kept = try #require(deps.items.first { $0.url.path == fx.resolve("~/Developer/kept/node_modules").path })

        // Vanish one artifact after scan and before moveToTrash.
        try FileManager.default.removeItem(at: vanished.url)

        let trash = TrashService(
            pathGuard: PathGuardTests.makeGuard(fx),
            ledger: TrashLedger(fileURL: fx.roots.appData.appendingPathComponent("trash-ledger.json"))
        )
        let outcome = trash.moveToTrash(
            [vanished, kept].map { TrashRequest(url: $0.url, allowedRoot: $0.allowedRoot) },
            module: .cleanup
        )
        #expect(outcome.failures.count == 1)
        #expect(outcome.failures.first?.path == vanished.url.path)
        #expect(outcome.moved.count == 1)
        #expect(outcome.moved.first?.original == kept.url.path)
        #expect(!FileManager.default.fileExists(atPath: kept.url.path))

        let undo = trash.undo(batch: outcome.batch)
        #expect(undo.failures.isEmpty)
        #expect(undo.restored.count == 1)
        #expect(FileManager.default.fileExists(atPath: kept.url.appendingPathComponent("left-pad/index.js").path))
    }
}
