import Foundation
import Testing
@testable import HousekeepingCore

extension Fixture {
    /// A minimal app bundle (Info.plist + a placeholder executable) at a fixture path.
    @discardableResult
    func appBundle(_ path: String, bundleID: String?, version: String = "1.0", build: String = "100",
                   executable: String? = nil, extra: [String: Any] = [:]) throws -> URL {
        let url = resolve(path)
        let exe = executable ?? url.deletingPathExtension().lastPathComponent
        var info: [String: Any] = ["CFBundleShortVersionString": version, "CFBundleVersion": build, "CFBundleExecutable": exe]
        if let bundleID { info["CFBundleIdentifier"] = bundleID }
        info.merge(extra) { $1 }
        _ = try plist("\(path)/Contents/Info.plist", info)
        try file("\(path)/Contents/MacOS/\(exe)", bytes: 4096)
        return url
    }

    func appRecord(_ path: String) -> AppRecord {
        var lister = AppLister(roots: roots)
        lister.sizing = .walk
        lister.ownBundleID = "app.housekeeping.mac"
        lister.ownBundleURL = nil
        return lister.readRecord(resolve(path), root: resolve(path).deletingLastPathComponent())
    }
}

@Suite("ApplicationsComponents")
struct ApplicationsComponentTests {
    static let uuid = "0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8F9"

    /// Two apps whose names and IDs overlap ("Notes" vs "NotesPlus", `com.example.notes` vs
    /// `com.example.notesplus`), a more specific sibling (`com.example.notes.pro`) and data for each.
    static func populate(_ fx: Fixture) throws {
        try fx.appBundle("/Applications/Notes.app", bundleID: "com.example.notes")
        try fx.appBundle("/Applications/NotesPlus.app", bundleID: "com.example.notesplus")
        try fx.appBundle("/Applications/Notes Pro.app", bundleID: "com.example.notes.pro")
        for path in ["~/Library/Application Support/Notes/db.sqlite", "~/Library/Application Support/NotesPlus/db.sqlite",
                     "~/Library/Application Support/com.example.notes/state", "~/Library/Caches/com.example.notes/c1",
                     "~/Library/Caches/com.example.notes.helper/c2", "~/Library/Caches/com.example.notesplus/c3",
                     "~/Library/Caches/com.example.notes.pro/c4", "~/Library/Containers/com.example.notes/Data/x",
                     "~/Library/Containers/com.example.notes.share-extension/Data/y",
                     "~/Library/Group Containers/group.com.example.notes/shared.db",
                     "~/Library/Group Containers/ABCDE12345.Shared/other.db",
                     "~/Library/HTTPStorages/com.example.notes/httpstorages.sqlite",
                     "~/Library/WebKit/com.example.notes/WebsiteData/x",
                     "~/Library/Cookies/com.example.notes.binarycookies",
                     "~/Library/Saved Application State/com.example.notes.savedState/windows.plist",
                     "~/Library/Logs/DiagnosticReports/Notes-2026-10-01-120000.ips",
                     "~/Library/Logs/DiagnosticReports/NotesPlus-2026-10-01-120000.ips",
                     "~/Library/Logs/Notes/app.log",
                     "~/Library/Preferences/com.example.notes.plist", "~/Library/Preferences/com.example.notesplus.plist",
                     "~/Library/Preferences/ByHost/com.example.notes.\(uuid).plist",
                     "/Library/Application Support/com.example.notes/license"] {
            try fx.file(path, bytes: 2048)
        }
        _ = try fx.plist("~/Library/LaunchAgents/com.example.notes.agent.plist", ["Label": "com.example.notes.agent"])
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.updater.plist", [
            "Label": "com.vendor.updater",
            "ProgramArguments": [fx.resolve("/Applications/Notes.app/Contents/Library/LoginItems/Updater.app").path]])
        _ = try fx.plist("~/Library/LaunchAgents/com.unrelated.job.plist", ["Label": "com.unrelated.job", "Program": "/bin/true"])
        _ = try fx.plist("/Library/LaunchDaemons/com.example.notes.helper.plist", ["Label": "com.example.notes.helper"])
        _ = try fx.plist("~/Library/Preferences/com.apple.dock.plist", ["persistent-apps": [
            ["tile-data": ["bundle-identifier": "com.example.notes",
                           "file-data": ["_CFURLString": "file:///Applications/Notes.app/", "_CFURLStringType": 15]]],
        ]])
    }

    static func finder(_ fx: Fixture, runner: (any CommandRunning)? = nil) -> ComponentFinder {
        ComponentFinder(roots: fx.roots, runner: runner, pathGuard: PathGuardTests.makeGuard(fx))
    }

    func names(_ components: [AppComponent]) -> Set<String> { Set(components.map(\.title)) }

    @Test func findsComponentsByBundleIDAndName() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let notes = await Self.finder(fx).components(for: fx.appRecord("/Applications/Notes.app"))
        #expect(names(notes) == [
            "Notes.app", "Kept in the Dock", "Notes", "com.example.notes", "com.example.notes.helper",
            "com.example.notes.share-extension", "group.com.example.notes", "com.example.notes.binarycookies",
            "com.example.notes.savedState", "Notes-2026-10-01-120000.ips", "com.example.notes.plist",
            "com.example.notes.\(Self.uuid).plist", "com.example.notes.agent.plist", "com.vendor.updater.plist",
            "com.example.notes.helper.plist",
        ])
        // Same-named entries in several folders (Application Support, Caches, Containers, Logs…) all count.
        #expect(notes.filter { $0.title == "com.example.notes" }.map(\.kind).sorted { $0.rawValue < $1.rawValue }
                == [.caches, .containers, .supportingFiles, .supportingFiles, .supportingFiles, .supportingFiles])
        #expect(notes.filter { $0.title == "Notes" }.map(\.kind).sorted { $0.rawValue < $1.rawValue } == [.logs, .supportingFiles])

        func component(_ title: String, _ kind: ComponentKind) throws -> AppComponent {
            try #require(notes.first { $0.title == title && $0.kind == kind })
        }
        // Certain matches are recommended; name matches and shared group data are not.
        #expect(try component("com.example.notes", .caches).isRecommended)
        #expect(try component("Notes", .supportingFiles).match == .name)
        #expect(try !component("Notes", .supportingFiles).isRecommended)
        #expect(try !component("group.com.example.notes", .containers).isRecommended)
        #expect(try component("com.vendor.updater.plist", .launchAgents).match == .program)
        // Root-owned locations and the Dock are listed only.
        #expect(try !component("com.example.notes.helper.plist", .launchAgents).canTrash)
        #expect(try !component("Kept in the Dock", .dockIcon).canTrash)
        let systemSupport = try #require(notes.first { $0.url?.path == fx.resolve("/Library/Application Support/com.example.notes").path })
        #expect(!systemSupport.canTrash)
        #expect(try component("com.example.notes", .caches).allocatedSize >= 2048)
    }

    @Test func noFalseMatchesBetweenSimilarApps() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let finder = Self.finder(fx)
        let notes = names(await finder.components(for: fx.appRecord("/Applications/Notes.app")))
        #expect(!notes.contains("NotesPlus"))
        #expect(!notes.contains("com.example.notesplus"))
        #expect(!notes.contains("com.example.notesplus.plist"))
        #expect(!notes.contains("NotesPlus-2026-10-01-120000.ips"))
        #expect(!notes.contains("com.example.notes.pro"))   // belongs to the installed "Notes Pro"
        #expect(!notes.contains("ABCDE12345.Shared"))
        #expect(!notes.contains("com.unrelated.job.plist"))

        let plus = names(await finder.components(for: fx.appRecord("/Applications/NotesPlus.app")))
        #expect(plus == ["NotesPlus.app", "NotesPlus", "com.example.notesplus", "com.example.notesplus.plist",
                         "NotesPlus-2026-10-01-120000.ips"])
    }

    @Test func receiptsComeFromPkgutilThroughTheRunner() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.populate(fx)
        let runner = RecordingCommandRunner { _, args in
            switch args.first {
            case "--pkgs": CommandResult(status: 0, stdout: "com.apple.pkg.Core\ncom.example.notes.pkg\ncom.example.notesplus\n", stderr: "")
            case "--file-info": CommandResult(status: 0, stdout: "volume: /\npath: x\n\npkgid: com.example.installer\npkg-version: 1\n", stderr: "")
            case "--files": CommandResult(status: 0, stdout: "Applications\nApplications/Notes.app\nApplications/Notes.app/Contents\n", stderr: "")
            default: CommandResult(status: 1, stdout: "", stderr: "unexpected")
            }
        }
        let app = fx.appRecord("/Applications/Notes.app")
        let receipts = await Self.finder(fx, runner: runner).components(for: app).filter { $0.kind == .receipts }
        #expect(receipts.map(\.packageID) == ["com.example.notes.pkg", "com.example.installer"])
        #expect(receipts.allSatisfy { !$0.canTrash && $0.detail?.contains("Lists 3 installed paths") == true })
        // Only read-only pkgutil queries ran.
        #expect(runner.calls.allSatisfy { $0.first == PackageReceipts.pkgutil && ["--pkgs", "--file-info", "--files"].contains($0[1]) })
        #expect(runner.calls.contains([PackageReceipts.pkgutil, "--file-info", app.url.path]))
    }

    @Test func symlinkedComponentCannotEscape() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Notes.app", bundleID: "com.example.notes")
        try fx.file("/outside/precious.txt", bytes: 4096)
        try fx.dir("~/Library/Caches")
        try fx.symlink("~/Library/Caches/com.example.notes", to: fx.resolve("/outside").path)
        let components = await Self.finder(fx).components(for: fx.appRecord("/Applications/Notes.app"))
        let link = try #require(components.first { $0.title == "com.example.notes" })
        #expect(!link.canTrash)
        #expect(link.allocatedSize < 4096) // the link itself, never the target
    }

    @Test func permissionDeniedAndEmptyLibrary() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Notes.app", bundleID: "com.example.notes")
        let empty = await Self.finder(fx).components(for: fx.appRecord("/Applications/Notes.app"))
        #expect(empty.map(\.kind) == [.binaries])

        try fx.file("~/Library/Caches/com.example.notes/c", bytes: 10)
        let caches = fx.resolve("~/Library/Caches")
        fx.lock(caches)
        let finder = Self.finder(fx)
        #expect(finder.deniedFolders.map(\.path).contains(caches.path))
        #expect(await finder.components(for: fx.appRecord("/Applications/Notes.app")).map(\.kind) == [.binaries])
    }

    @Test func matcherRules() {
        #expect(ComponentMatcher.belongs("com.a.b", to: "com.a.b"))
        #expect(ComponentMatcher.belongs("COM.A.B.helper", to: "com.a.b"))
        #expect(!ComponentMatcher.belongs("com.a.bplus", to: "com.a.b"))
        #expect(!ComponentMatcher.belongs("com.a", to: "com.a.b"))
        #expect(ComponentMatcher.identifier(fromEntryName: "com.a.b.plist") == "com.a.b")
        #expect(ComponentMatcher.identifier(fromEntryName: "com.a.b.savedState") == "com.a.b")
        #expect(ComponentMatcher.identifier(fromEntryName: "com.a.b.\(Self.uuid).plist", byHost: true) == "com.a.b")
        #expect(ComponentMatcher.identifier(fromEntryName: "com.a.b.0123456789ab.plist", byHost: true) == "com.a.b")
        #expect(ComponentMatcher.identifier(fromEntryName: "com.a.b.0123456789ab.plist") == "com.a.b.0123456789ab")
        #expect(ComponentMatcher.nameMatches("notes", names: ["Notes"]))
        #expect(!ComponentMatcher.nameMatches("NotesPlus", names: ["Notes"]))
        #expect(!ComponentMatcher.nameMatches("Go", names: ["Go"])) // too short to be trusted
        #expect(ComponentMatcher.isDiagnosticReport("Notes_2026-10-01_host.crash", executable: "Notes"))
        #expect(!ComponentMatcher.isDiagnosticReport("Notes Helper-2026-10-01.ips", executable: "Notes"))
        #expect(!ComponentMatcher.isDiagnosticReport("Notes-2026.txt", executable: "Notes"))
        #expect(ComponentMatcher.strippingGroupPrefix("group.com.a.b", teamID: nil) == "com.a.b")
        #expect(ComponentMatcher.strippingGroupPrefix("ABCDE12345.com.a.b", teamID: "ABCDE12345") == "com.a.b")
        #expect(ComponentMatcher.strippingGroupPrefix("ABCDE12345.com.a.b", teamID: "OTHER12345") == nil)
        #expect(ComponentMatcher.looksLikeBundleID("com.vendor.app"))
        #expect(ComponentMatcher.looksLikeBundleID("us.zoom.xos"))
        #expect(!ComponentMatcher.looksLikeBundleID("com.vendor"))
        #expect(!ComponentMatcher.looksLikeBundleID("Google"))
        #expect(!ComponentMatcher.looksLikeBundleID("UBF8T346G9.Office.x"))
        #expect(!ComponentMatcher.looksLikeBundleID("com..app"))
        #expect(ComponentMatcher.isAppleNamespace("com.apple.Safari"))
        #expect(ComponentMatcher.isAppleNamespace("group.com.apple.notes"))
        #expect(!ComponentMatcher.isAppleNamespace("com.applesauce.app"))
    }
}
