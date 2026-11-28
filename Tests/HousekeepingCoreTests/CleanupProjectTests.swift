import Foundation
import Testing
@testable import HousekeepingCore

/// M21: what a real-Mac audit found that Cleanup missed: old project dependencies, tool leftovers, XcodeBuildMCP data,
/// and finished-with downloads.
@Suite("CleanupProjects")
struct CleanupProjectTests {
    /// Backdates `path` and everything inside it (children first, so folder dates stick).
    static func ageTree(_ fx: Fixture, _ path: String, days: Double) throws {
        let root = fx.resolve(path)
        let date = Date().addingTimeInterval(-days * 86_400)
        let inside = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
        for url in inside.reversed() + [root] {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
    }

    static func node(_ fx: Fixture, _ project: String, lock: Bool = true) throws {
        try fx.file("\(project)/package.json")
        if lock { try fx.file("\(project)/package-lock.json") }
        try fx.file("\(project)/node_modules/.package-lock.json")
        try fx.file("\(project)/node_modules/left-pad/index.js", bytes: 20_000)
        try fx.file("\(project)/node_modules/left-pad/node_modules/inner/i.js", bytes: 5_000)
    }

    static func items(_ result: ModuleResult, _ info: CategoryInfo) throws -> [String: ScanItem] {
        let category = try CleanupDeveloperTests.category(result, info)
        return Dictionary(uniqueKeysWithValues: category.items.map { ($0.url.path, $0) })
    }

    @Test func projectDependenciesNeedALockfileAndAnIdleProject() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.node(fx, "~/Developer/old-app")
        try Self.node(fx, "~/Developer/active-app")
        try Self.node(fx, "~/Developer/no-lock", lock: false)
        try fx.file("~/old-py/requirements.txt")
        try fx.file("~/old-py/.venv/pyvenv.cfg")
        try fx.file("~/old-py/.venv/lib/site.py", bytes: 9_000)
        try fx.file("~/Developer/not-a-venv/requirements.txt")
        try fx.file("~/Developer/not-a-venv/venv/notes.txt", bytes: 9_000) // no pyvenv.cfg: someone's own folder
        try fx.file("~/Developer/rusty/Cargo.toml")
        try fx.file("~/Developer/rusty/target/CACHEDIR.TAG")
        try fx.file("~/Developer/rusty/target/debug/app", bytes: 9_000)
        try Self.node(fx, "~/Documents/doc-app")            // protected folder: only with Full Disk Access
        try Self.node(fx, "~/Library/lib-app")              // never searched
        try Self.node(fx, "~/a/b/c/d/too-deep")             // deeper than 3 levels
        try Self.node(fx, "/outside/linked-app")
        try fx.symlink("~/Developer/linked-app", to: fx.resolve("/outside/linked-app").path) // links aren't followed
        for path in ["~/Developer/old-app", "~/Developer/active-app", "~/Developer/no-lock", "~/old-py",
                     "~/Developer/not-a-venv", "~/Developer/rusty", "~/Documents/doc-app", "~/Library/lib-app",
                     "~/a/b/c/d/too-deep", "/outside/linked-app"] {
            try Self.ageTree(fx, path, days: 90)
        }
        try fx.file("~/Developer/active-app/src/today.js") // worked on today: its packages are only listed
        // A `git status` today rewrites the index, but nobody worked on the project: still idle.
        try fx.file("~/Developer/old-app/.git/logs/HEAD")
        try Self.ageTree(fx, "~/Developer/old-app/.git", days: 90)
        try fx.file("~/Developer/old-app/.git/index")
        try fx.file("~/Developer/rusty/.git/logs/HEAD") // committed today
        try fx.file("~/node_modules/stray/package.json")   // a top-level ~/node_modules is never searched
        try fx.file("~/node_modules/stray/package-lock.json")
        try fx.file("~/node_modules/stray/node_modules/.bin/x")

        let found = try Self.items(await CleanupDeveloperTests.scan(fx), CleanupCatalog.projectDependencies)
        func item(_ path: String) -> ScanItem? { found[fx.resolve(path).path] }
        let old = try #require(item("~/Developer/old-app/node_modules"))
        #expect(old.risk == .safe && old.selected && old.title == "old-app · Node packages")
        #expect(old.allocatedSize >= 25_000) // nested packages counted inside, not listed on their own
        let active = try #require(item("~/Developer/active-app/node_modules"))
        #expect(active.risk == .review && !active.selected)
        #expect(item("~/old-py/.venv")?.risk == .safe)
        let rusty = try #require(item("~/Developer/rusty/target"))
        #expect(rusty.title == "rusty · Rust build" && rusty.risk == .review)
        for path in ["~/Developer/no-lock/node_modules", "~/Developer/not-a-venv/venv", "~/Documents/doc-app/node_modules",
                     "~/Library/lib-app/node_modules", "~/a/b/c/d/too-deep/node_modules",
                     "~/Developer/linked-app/node_modules", "~/Developer/old-app/node_modules/left-pad/node_modules",
                     "~/node_modules/stray/node_modules"] {
            #expect(item(path) == nil, "\(path) shouldn't be listed")
        }
        #expect(found.count == 4)

        let withAccess = try Self.items(await CleanupDeveloperTests.scan(fx, options: CleanupOptions(fullDiskAccess: true)),
                                        CleanupCatalog.projectDependencies)
        #expect(withAccess[fx.resolve("~/Documents/doc-app/node_modules").path]?.risk == .safe)
    }

    @Test func toolLeftoversOlderThanAnHourAreTicked() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/.cache/frida/frida-old/agent.dylib", bytes: 30_000)
        try Self.ageTree(fx, "~/.cache/frida/frida-old", days: 0.1)
        try fx.file("~/.cache/frida/frida-new/agent.dylib", bytes: 30_000) // may be in use right now
        try fx.file("~/.cache/frida/settings/keep.json", bytes: 30_000)    // not a leftover
        let found = try Self.items(await CleanupDeveloperTests.scan(fx), CleanupCatalog.toolLeftovers)
        #expect(found[fx.resolve("~/.cache/frida/frida-old").path]?.risk == .safe)
        #expect(found[fx.resolve("~/.cache/frida/frida-new").path]?.risk == .review)
        #expect(found.count == 2)
    }

    @Test func xcodeBuildMCPDataJoinsXcodeBuildData() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let root = "~/Library/Developer/XcodeBuildMCP/workspaces"
        try fx.file("\(root)/Birthdays-b0dbc8040ecd/DerivedData/x.o", bytes: 9_000)
        try Self.ageTree(fx, "\(root)/Birthdays-b0dbc8040ecd", days: 64)
        try fx.file("\(root)/hubseo-0ac2330f5d41/DerivedData/y.o", bytes: 9_000)
        let found = try Self.items(await CleanupDeveloperTests.scan(fx), CleanupCatalog.xcodeBuildData)
        let old = try #require(found[fx.resolve("\(root)/Birthdays-b0dbc8040ecd").path])
        #expect(old.title == "XcodeBuildMCP · Birthdays" && old.risk == .safe)
        #expect(found[fx.resolve("\(root)/hubseo-0ac2330f5d41").path]?.risk == .review)
        #expect(CleanupSources.projectName("can-fe4044d52088") == "can")
        #expect(CleanupSources.projectName("Deduct-Local-2dd449e88edb") == "Deduct-Local")
        #expect(CleanupSources.projectName("workspace") == "workspace")
        #expect(CleanupSources.projectName("my-app-final") == "my-app-final")
    }

    @Test func finishedWithDownloadsAreTicked() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("/Applications/Qoder.app")
        try fx.file("~/Downloads/movie.iso.crdownload", bytes: 5_000)
        try CleanupDeveloperTests.age(fx, "~/Downloads/movie.iso.crdownload", days: 2)
        try fx.file("~/Downloads/fresh.zip.crdownload", bytes: 5_000) // may still be downloading
        try fx.dir("~/Downloads/Qoder Installer.app")
        try fx.dir("~/Downloads/Other Installer.app")                 // Other isn't installed
        try fx.file("~/Downloads/report.part.pdf", bytes: 5_000)
        let entries = try DirectoryListing.list(fx.resolve("~/Downloads")).get()
        let notes = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, DownloadsLens.leftoverNote($0, roots: fx.roots)) })
        #expect(notes["movie.iso.crdownload"]! != nil)
        #expect(notes["Qoder Installer.app"]! == "Installer of Qoder, which is installed")
        #expect(notes["fresh.zip.crdownload"]! == nil && notes["Other Installer.app"]! == nil && notes["report.part.pdf"]! == nil)
    }
}

/// M24b: every dependency and build-cache kind, each proven by files beside the folder and a marker inside.
extension CleanupProjectTests {
    /// A file name that satisfies one pattern group: the first exact name, or "sample.ext" for a "*.ext" pattern.
    static func sample(_ names: Set<String>) -> String {
        let name = names.sorted()[0]
        return name.hasPrefix("*") ? "sample" + name.dropFirst() : name
    }

    /// One idle project holding exactly this kind's folder, with the same bytes beside and inside (CocoaPods compares them).
    static func project(_ fx: Fixture, _ path: String, kind: CleanupSources.DependencyKind) throws {
        for group in kind.needs { try fx.file("\(path)/\(Self.sample(group))", bytes: 9_000) }
        try fx.file("\(path)/\(kind.folder)/\(Self.sample(kind.marker))", bytes: 9_000)
        try Self.ageTree(fx, path, days: 90)
    }

    @Test func everyDependencyKindIsFoundFromItsOwnFixture() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let kinds = CleanupSources.dependencyKinds
        for (index, kind) in kinds.enumerated() { try Self.project(fx, "~/Developer/kind-\(index)", kind: kind) }
        let found = try Self.items(await CleanupDeveloperTests.scan(fx), CleanupCatalog.projectDependencies)
        for (index, kind) in kinds.enumerated() {
            let label = "\(kind.folder) (\(kind.title))"
            let item = try #require(found[fx.resolve("~/Developer/kind-\(index)/\(kind.folder)").path], "\(label)")
            #expect(item.title == "kind-\(index) · \(kind.title)", "\(label)")
            #expect(item.risk == kind.risk && item.selected == (kind.risk == .safe), "\(label)")
        }
        #expect(found.count == kinds.count)
    }

    @Test func podsAreTickedOnlyWhenManifestMatchesPodfileLock() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let lock = Data("PODS:\n  - Alamofire (5.9.1)\n".utf8)
        try fx.file("~/Developer/same/Podfile.lock", contents: lock)
        try fx.file("~/Developer/same/Pods/Manifest.lock", contents: lock)
        try fx.file("~/Developer/same/Pods/Alamofire/Source/A.swift", bytes: 9_000)
        try fx.file("~/Developer/changed/Podfile.lock", contents: lock + Data("  - Kingfisher (7.0)\n".utf8))
        try fx.file("~/Developer/changed/Pods/Manifest.lock", contents: lock)
        try fx.file("~/Developer/changed/Pods/Alamofire/Source/A.swift", bytes: 9_000)
        for path in ["~/Developer/same", "~/Developer/changed"] { try Self.ageTree(fx, path, days: 90) }
        let found = try Self.items(await CleanupDeveloperTests.scan(fx), CleanupCatalog.projectDependencies)
        #expect(found[fx.resolve("~/Developer/same/Pods").path]?.risk == .safe)
        let changed = try #require(found[fx.resolve("~/Developer/changed/Pods").path])
        #expect(changed.risk == .review && !changed.selected)
        #expect(changed.detail == "Podfile.lock changed since the last install")
    }

    @Test func gradleBuildNeedsAGradleSiblingAndStaysReview() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Developer/android/build.gradle.kts")
        try fx.file("~/Developer/android/.gradle/buildOutputCleanup/cache.properties", bytes: 9_000)
        try fx.file("~/Developer/android/build/intermediates/x.o", bytes: 9_000)
        try fx.file("~/Developer/script/build.gradle.kts") // no .gradle beside: not shown to be Gradle's output
        try fx.file("~/Developer/script/build/intermediates/x.o", bytes: 9_000)
        for path in ["~/Developer/android", "~/Developer/script"] { try Self.ageTree(fx, path, days: 90) }
        let found = try Self.items(await CleanupDeveloperTests.scan(fx), CleanupCatalog.projectDependencies)
        #expect(found[fx.resolve("~/Developer/android/.gradle").path]?.risk == .safe)
        let build = try #require(found[fx.resolve("~/Developer/android/build").path])
        #expect(build.risk == .review && !build.selected && build.title == "android · Gradle build")
        #expect(found[fx.resolve("~/Developer/script/build").path] == nil)
        #expect(found.count == 2)
    }

    @Test func pythonCachesNeedAPythonFileBesideThem() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Developer/tool/main.py")
        try fx.file("~/Developer/tool/.pytest_cache/CACHEDIR.TAG", bytes: 9_000)
        try fx.file("~/Developer/notes/README.md")
        try fx.file("~/Developer/notes/.pytest_cache/CACHEDIR.TAG", bytes: 9_000)
        for path in ["~/Developer/tool", "~/Developer/notes"] { try Self.ageTree(fx, path, days: 90) }
        let found = try Self.items(await CleanupDeveloperTests.scan(fx), CleanupCatalog.projectDependencies)
        #expect(found[fx.resolve("~/Developer/tool/.pytest_cache").path]?.title == "tool · pytest cache")
        #expect(found.count == 1)
    }

    @Test func genericFolderNamesStayReviewAndUserOutputIsNeverAKind() {
        let kinds = CleanupSources.dependencyKinds
        #expect(kinds.count >= 40)
        let generic: Set<String> = ["build", "vendor", "bin", "Binaries", "htmlcov"]
        #expect(kinds.filter { generic.contains($0.folder) }.allSatisfy { $0.risk == .review })
        let never: Set<String> = ["Saved", "Build", "Builds", "zig-out", "MemoryCaptures", "dist", "coverage", "out", "public"]
        #expect(kinds.allSatisfy { !never.contains($0.folder) })
        #expect(kinds.allSatisfy { !$0.needs.isEmpty && !$0.marker.isEmpty })
    }
}
