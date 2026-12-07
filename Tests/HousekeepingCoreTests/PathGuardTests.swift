import Foundation
import Testing
@testable import HousekeepingCore

@Suite("PathGuard")
struct PathGuardTests {
    static func makeGuard(_ fx: Fixture) -> PathGuard {
        PathGuard(roots: fx.roots, appBundle: fx.resolve("/Applications/Housekeeper.app"), bundleID: "app.housekeeping.mac")
    }

    func expectDenied(_ fx: Fixture, _ item: String, within root: String, rule: String? = nil,
                      sourceLocation: SourceLocation = #_sourceLocation) {
        let pathGuard = Self.makeGuard(fx)
        do {
            try pathGuard.validate(fx.resolve(item), within: fx.resolve(root))
            Issue.record("expected \(item) to be denied", sourceLocation: sourceLocation)
        } catch {
            guard case .denied(_, let actual) = error else {
                Issue.record("expected denial, got \(error)", sourceLocation: sourceLocation)
                return
            }
            if let rule { #expect(actual == rule, sourceLocation: sourceLocation) }
        }
    }

    @Test(arguments: ["/System", "/usr", "/bin", "/sbin", "/private/var/db"])
    func systemLocationsAreDenied(_ location: String) throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("\(location)/inner/file", bytes: 10)
        expectDenied(fx, "\(location)/inner/file", within: "/", rule: location)
        expectDenied(fx, "\(location)/inner", within: location, rule: location)
    }

    @Test func realSystemPathsAreDeniedEvenWithFixtureRoots() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let pathGuard = Self.makeGuard(fx)
        #expect(throws: PathGuardError.self) {
            try pathGuard.validate(URL(fileURLWithPath: "/usr/bin/true"), within: URL(fileURLWithPath: "/usr"))
        }
        #expect(throws: PathGuardError.self) {
            try pathGuard.validate(URL(fileURLWithPath: "/System/Library"), within: URL(fileURLWithPath: "/System"))
        }
    }

    @Test(arguments: [
        ("~/Library/Keychains/login.keychain-db", "~/Library/Keychains"),
        ("~/Library/Mobile Documents/com~apple~CloudDocs/notes.txt", "~/Library/Mobile Documents"),
        ("~/Library/Messages/chat.db", "~/Library/Messages"),
        ("~/Library/Mail/V10/inbox/1.emlx", "~/Library/Mail"),
    ])
    func homeLocationsAreDenied(_ item: String, _ rule: String) throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file(item, bytes: 10)
        expectDenied(fx, item, within: "~/Library", rule: rule)
    }

    @Test func mailDownloadsAreAllowed() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let pathGuard = Self.makeGuard(fx)
        let inMail = try fx.file("~/Library/Mail/Mail Downloads/report.pdf")
        try pathGuard.validate(inMail, within: fx.resolve("~/Library/Mail/Mail Downloads"))
        let container = try fx.file("~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/x/a.pdf")
        try pathGuard.validate(container, within: fx.resolve("~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"))
        let legacy = try fx.file("~/Library/Mail Downloads/b.pdf")
        try pathGuard.validate(legacy, within: fx.resolve("~/Library/Mail Downloads"))
    }

    @Test func photosLibrariesAreDenied() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Pictures/Photos Library.photoslibrary/database/Photos.sqlite")
        expectDenied(fx, "~/Pictures/Photos Library.photoslibrary", within: "~/Pictures", rule: "*.photoslibrary")
        expectDenied(fx, "~/Pictures/Photos Library.photoslibrary/database/Photos.sqlite", within: "~/Pictures")
        // A folder that contains a library is denied at action time…
        try fx.file("~/Pictures/Old/Archive.PHOTOSLIBRARY/db", bytes: 10)
        expectDenied(fx, "~/Pictures/Old", within: "~/Pictures", rule: "contains a Photos library")
        // …but scans (no descendant walk) may still list it.
        #expect(throws: Never.self) {
            try Self.makeGuard(fx).validate(fx.resolve("~/Pictures/Old"), within: fx.resolve("~/Pictures"), checkDescendants: false)
        }
    }

    @Test func ownBundleAndDataAreDenied() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/Applications/Housekeeper.app/Contents/MacOS/Housekeeper")
        try fx.file("~/Library/Application Support/Housekeeping/trash-ledger.json")
        try fx.file("~/Library/Caches/app.housekeeping.mac/cache.db")
        try fx.file("~/Library/Preferences/app.housekeeping.mac.plist")
        expectDenied(fx, "/Applications/Housekeeper.app", within: "/Applications", rule: "HouseKeeper app")
        expectDenied(fx, "/Applications/Housekeeper.app/Contents/MacOS/Housekeeper", within: "/Applications")
        expectDenied(fx, "~/Library/Application Support/Housekeeping/trash-ledger.json", within: "~/Library", rule: "HouseKeeper data")
        expectDenied(fx, "~/Library/Caches/app.housekeeping.mac", within: "~/Library/Caches", rule: "HouseKeeper data")
        expectDenied(fx, "~/Library/Preferences/app.housekeeping.mac.plist", within: "~/Library/Preferences")
    }

    @Test func ancestorsOfProtectedLocationsAreDenied() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Keychains/k", bytes: 1)
        try fx.file("~/Library/Application Support/Housekeeping/settings.json", bytes: 1)
        expectDenied(fx, "~/Library", within: "~")
        expectDenied(fx, "~/Library/Application Support", within: "~/Library", rule: "HouseKeeper data")
    }

    @Test func symlinkEscapingTheRootIsDenied() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let pathGuard = Self.makeGuard(fx)
        try fx.file("/outside/precious.txt")
        let caches = try fx.dir("~/Library/Caches")
        let link = try fx.symlink("~/Library/Caches/evil", to: fx.resolve("/outside").path)
        #expect(throws: PathGuardError.outsideAllowedRoot(fx.resolve("/outside").path)) {
            try pathGuard.validate(link, within: caches)
        }
        // A file reached through a symlinked parent folder resolves outside too.
        #expect(throws: PathGuardError.self) {
            try pathGuard.validate(fx.resolve("~/Library/Caches/evil/precious.txt"), within: caches)
        }
        // A link pointing at a protected place is denied by rule.
        try fx.file("~/Library/Keychains/login.keychain-db")
        try fx.symlink("~/Library/Caches/kc", to: fx.resolve("~/Library/Keychains").path)
        expectDenied(fx, "~/Library/Caches/kc", within: "~/Library/Caches", rule: "~/Library/Keychains")
    }

    @Test func symlinkInsideTheRootIsAllowed() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Caches/real/data.bin")
        let link = try fx.symlink("~/Library/Caches/alias", to: fx.resolve("~/Library/Caches/real").path)
        let location = try Self.makeGuard(fx).validate(link, within: fx.resolve("~/Library/Caches"))
        #expect(location.lastPathComponent == "alias")
    }

    @Test func danglingMissingRootAndTraversalAreRefused() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let pathGuard = Self.makeGuard(fx)
        let caches = try fx.dir("~/Library/Caches")
        let dangling = try fx.symlink("~/Library/Caches/dangling", to: "/nonexistent/target")
        #expect(throws: PathGuardError.notFound(dangling.path)) { try pathGuard.validate(dangling, within: caches) }
        #expect(throws: PathGuardError.self) { try pathGuard.validate(caches.appendingPathComponent("missing"), within: caches) }
        let logs = try fx.dir("~/Library/Logs")
        #expect(throws: PathGuardError.isAllowedRoot(logs.path)) { try pathGuard.validate(logs, within: logs) }
        // Caches itself is also an ancestor of Housekeeper's own cache, so a rule fires first.
        #expect(throws: PathGuardError.self) { try pathGuard.validate(caches, within: caches) }
        try fx.file("~/Documents/thesis.pdf")
        #expect(throws: PathGuardError.self) {
            try pathGuard.validate(caches.appendingPathComponent("../../Documents/thesis.pdf"), within: caches)
        }
        #expect(throws: PathGuardError.allowedRootUnavailable(fx.resolve("/gone").path)) {
            try pathGuard.validate(caches, within: fx.resolve("/gone"))
        }
    }

    @Test func ordinaryItemInsideRootIsAllowed() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let item = try fx.file("~/Library/Caches/com.example.app/blob.bin")
        let pathGuard = Self.makeGuard(fx)
        try pathGuard.validate(item.deletingLastPathComponent(), within: fx.resolve("~/Library/Caches"))
        #expect(pathGuard.allows(item, within: fx.resolve("~/Library/Caches")))
    }

    @Test func checkDenyRulesWithoutAncestorsAllowsParentsOfProtectedSiblings() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Library/Keychains/login.keychain-db")
        try fx.file("~/Library/Application Support/Housekeeping/trash-ledger.json")
        try fx.file("~/Library/Caches/app.housekeeping.mac/cache.db")
        try fx.file("~/Library/Preferences/app.housekeeping.mac.plist")
        let pathGuard = Self.makeGuard(fx)

        for siblingParent in ["~/Library", "~/Library/Caches", "~/Library/Preferences", "~/Library/Application Support"] {
            #expect(throws: PathGuardError.self) {
                try pathGuard.checkDenyRules(fx.resolve(siblingParent).path, includeAncestors: true)
            }
            #expect(throws: Never.self) {
                try pathGuard.checkDenyRules(fx.resolve(siblingParent).path, includeAncestors: false)
            }
        }
        for protected in [
            "~/Library/Keychains",
            "~/Library/Application Support/Housekeeping",
            "~/Library/Caches/app.housekeeping.mac",
            "~/Library/Preferences/app.housekeeping.mac.plist",
        ] {
            #expect(throws: PathGuardError.self) {
                try pathGuard.checkDenyRules(fx.resolve(protected).path, includeAncestors: false)
            }
        }
    }
}
