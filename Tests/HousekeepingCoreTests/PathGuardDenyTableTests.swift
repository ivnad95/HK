import Foundation
import Testing
@testable import HousekeepingCore

/// M26 P4: the deny verdicts for tricky paths, pinned before the allocation-free rewrite and identical after it.
@Suite("PathGuard deny table")
struct PathGuardDenyTableTests {
    /// (item, allowed root, expected rule; nil = allowed). Items are created in the fixture before the check.
    static let table: [(String, String, String?)] = [
        ("~/Library/Keychains/login.keychain-db", "~/Library", "~/Library/Keychains"),
        ("~/library/keychains/login.keychain-db", "~/Library", "~/Library/Keychains"),
        ("~/Library/Keychains/", "~/Library", "~/Library/Keychains"),
        ("~/Library/Keychains/é.db", "~/Library", "~/Library/Keychains"),
        ("~/Library/Keychainsx/file", "~/Library", nil),
        ("~/Library2/file", "~", nil),
        ("~/Library", "~", "~/Library/Keychains"),
        ("~/Library/Mail/V10/inbox/1.emlx", "~/Library", "~/Library/Mail"),
        ("~/Library/Mail/Mail Downloads/a.pdf", "~/Library", nil),
        ("~/Library/Mail/MAIL DOWNLOADS/b.pdf", "~/Library", nil),
        ("~/Library/MailBox/c.pdf", "~/Library", nil),
        ("~/Pictures/Photos Library.photoslibrary/database/Photos.sqlite", "~/Pictures", "*.photoslibrary"),
        ("~/Pictures/Old.PhotosLibrary/x", "~/Pictures", "*.photoslibrary"),
        ("~/Pictures/Old.photoslibraryz/x", "~/Pictures", nil),
        ("/private/var/db/dslocal/x", "/private/var", "/private/var/db"),
        ("/private/var/dbx/x", "/private/var", nil),
        ("~/Library/Caches/app.housekeeping.mac/c", "~/Library/Caches", "HouseKeeper data"),
        ("~/Library/Caches/app.housekeeping.mac2/c", "~/Library/Caches", nil),
        ("~/Desktop/Résumé/notes.txt", "~/Desktop", nil),
        ("~/Desktop/photos.PHOTOSLIBRARY.bak/x", "~/Desktop", nil),
    ]

    @Test func verdictsMatchTheTable() throws {
        let fx = try Fixture()
        defer { fx.remove() }
        try fx.file("~/Library/Keychains/login.keychain-db")
        for (item, _, _) in Self.table where !item.hasSuffix("/") && item != "~/Library" {
            try fx.file(item)
        }
        let pathGuard = PathGuardTests.makeGuard(fx)
        for (item, root, expected) in Self.table {
            let url = URL(fileURLWithPath: fx.resolve(item).path + (item.hasSuffix("/") ? "/" : ""))
            var actual: String?
            do {
                try pathGuard.validate(url, within: fx.resolve(root), checkDescendants: false)
            } catch {
                guard case .denied(_, let rule) = error else {
                    Issue.record("\(item): expected a deny rule or allowed, got \(error)")
                    continue
                }
                actual = rule
            }
            #expect(actual == expected, "\(item) within \(root)")
            #expect(pathGuard.allows(url, within: fx.resolve(root)) == (expected == nil), "\(item) allows")
        }
    }
}
