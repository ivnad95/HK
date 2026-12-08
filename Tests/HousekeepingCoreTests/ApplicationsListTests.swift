import Foundation
import Testing
@testable import HousekeepingCore

@Suite("ApplicationsList")
struct ApplicationsListTests {
    func lister(_ fx: Fixture) -> AppLister {
        var lister = AppLister(roots: fx.roots)
        lister.sizing = .walk
        lister.ownBundleID = "app.housekeeping.mac"
        lister.ownBundleURL = nil
        return lister
    }

    @Test func listsAppsWithMetadata() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor", version: "3.1", build: "310",
                         extra: ["SUFeedURL": "https://updates.inkwell.example/appcast.xml",
                                 "NSHumanReadableCopyright": "Copyright © 2024 Inkwell Labs. All rights reserved."])
        try fx.appBundle("/Applications/Storefront.app", bundleID: "com.store.front")
        try fx.file("/Applications/Storefront.app/Contents/_MASReceipt/receipt", bytes: 512)
        try fx.appBundle("/Applications/Utilities/Tool.app", bundleID: "com.tool.util")
        try fx.appBundle("~/Applications/Home.app", bundleID: "com.home.app")
        try fx.appBundle("/Applications/Housekeeper.app", bundleID: "app.housekeeping.mac")
        try fx.file("/Applications/Broken.app/Contents/Resources/readme", bytes: 100) // no Info.plist
        try fx.file("/elsewhere/Real.app/Contents/Info.plist", bytes: 10)
        try fx.symlink("/Applications/Linked.app", to: fx.resolve("/elsewhere/Real.app").path)
        try fx.file("/Applications/notes.txt", bytes: 10)

        let listing = lister(fx).list()
        #expect(listing.unreadableFolders.isEmpty)
        #expect(listing.apps.map(\.name) == ["Broken", "Home", "Housekeeper", "Inkwell", "Storefront", "Tool"])

        let inkwell = try #require(listing.apps.first { $0.name == "Inkwell" })
        #expect(inkwell.bundleID == "com.inkwell.editor")
        #expect(inkwell.version == "3.1" && inkwell.build == "310")
        #expect(inkwell.sparkleFeed?.absoluteString == "https://updates.inkwell.example/appcast.xml")
        #expect(!inkwell.isAppStore)
        #expect(inkwell.allocatedSize >= 4096)
        #expect(inkwell.allowedRoot.path == fx.resolve("/Applications").path)
        #expect(inkwell.canUninstall)
        #expect(inkwell.signing.isSuspicious) // a fixture bundle has no signature
        #expect(inkwell.vendorDisplayName == "Unsigned")

        #expect(listing.apps.first { $0.name == "Storefront" }?.isAppStore == true)
        let tool = try #require(listing.apps.first { $0.name == "Tool" })
        #expect(tool.allowedRoot.path == fx.resolve("/Applications").path) // nested folder, same allowed root
        #expect(listing.apps.first { $0.name == "Home" }?.allowedRoot.path == fx.resolve("~/Applications").path)
        #expect(listing.apps.first { $0.name == "Housekeeper" }?.lockReason == "This is HouseKeeper")
        #expect(listing.apps.first { $0.name == "Broken" }?.bundleID == nil)
    }

    @Test func emptyMissingAndUnreadableFolders() throws {
        let fx = try Fixture(); defer { fx.remove() }
        #expect(lister(fx).list().apps.isEmpty) // neither folder exists
        try fx.dir("/Applications")
        let home = try fx.dir("~/Applications")
        try fx.appBundle("~/Applications/Hidden.app", bundleID: "com.hidden")
        fx.lock(home)
        let listing = lister(fx).list()
        #expect(listing.apps.isEmpty)
        #expect(listing.unreadableFolders.map(\.path) == [home.path])
    }

    @Test func unusedMeansNinetyDaysWithoutUse() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func app(lastUsed: Date?, added: Date?) -> AppRecord {
            AppRecord(url: URL(fileURLWithPath: "/Applications/X.app"), allowedRoot: URL(fileURLWithPath: "/Applications"),
                      name: "X", bundleID: "com.x", lastUsed: lastUsed, dateAdded: added)
        }
        let day: TimeInterval = 86_400
        #expect(app(lastUsed: now - 91 * day, added: nil).isUnused(now: now))
        #expect(!app(lastUsed: now - 10 * day, added: now - 400 * day).isUnused(now: now))
        #expect(app(lastUsed: nil, added: now - 200 * day).isUnused(now: now)) // never opened since added
        #expect(!app(lastUsed: nil, added: now - 5 * day).isUnused(now: now))
        #expect(!app(lastUsed: nil, added: nil).isUnused(now: now)) // unknown is not "unused"
    }

    @Test func listingIsReadOnly() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        try ApplicationsComponentTests.populate(fx)
        let before = try CleanupScannerTests().snapshot(fx.root)
        _ = lister(fx).list()
        #expect(try CleanupScannerTests().snapshot(fx.root) == before)
    }
}

@Suite("ApplicationsSigning")
struct ApplicationsSigningTests {
    @Test func classification() {
        let adhoc = SecCodeSignatureFlags.adhoc.rawValue
        #expect(CodeSigning.classify(hasSignature: false, flags: 0, teamID: nil, leafCertificate: nil) == .unsigned)
        #expect(CodeSigning.classify(hasSignature: true, flags: adhoc, teamID: nil, leafCertificate: nil) == .adHoc)
        #expect(CodeSigning.classify(hasSignature: true, flags: adhoc | 0x20000, teamID: nil, leafCertificate: nil) == .adHoc)
        #expect(CodeSigning.classify(hasSignature: true, flags: 0x10000, teamID: "AB12CD34EF",
                                     leafCertificate: "Developer ID Application: Example Ltd (AB12CD34EF)") == .developer)
        #expect(CodeSigning.classify(hasSignature: true, flags: 0, teamID: nil, leafCertificate: "Software Signing") == .apple)
        #expect(CodeSigning.classify(hasSignature: true, flags: 0, teamID: nil, leafCertificate: "macOS Software Signing") == .apple)
        #expect(SigningInfo(status: .adHoc).isSuspicious && SigningInfo(status: .unsigned).isSuspicious)
        #expect(!SigningInfo(status: .developer, teamID: "X").isSuspicious && !SigningInfo(status: .apple).isSuspicious)
    }

    @Test func vendorNames() {
        #expect(CodeSigning.vendor(fromCertificate: "Developer ID Application: Example Ltd (AB12CD34EF)") == "Example Ltd")
        #expect(CodeSigning.vendor(fromCertificate: "Apple Development: Jo Smith (ZZ99ZZ99ZZ)") == "Jo Smith")
        #expect(CodeSigning.vendor(fromCertificate: "Software Signing") == "Apple")
        #expect(CodeSigning.vendor(fromCertificate: "Apple Mac OS Application Signing") == nil)
        #expect(CodeSigning.vendor(fromCopyright: "Copyright © 2019–2026 Example Ltd. All rights reserved.") == "Example Ltd")
        #expect(CodeSigning.vendor(fromCopyright: "© 2024 Tiny Tools") == "Tiny Tools")
        #expect(CodeSigning.vendor(fromCopyright: "Copyright 2024") == nil)

        let team = AppRecord(url: URL(fileURLWithPath: "/A.app"), allowedRoot: URL(fileURLWithPath: "/"), name: "A",
                             bundleID: nil, copyright: "© 2024 Store Vendor Inc.",
                             signing: SigningInfo(status: .developer, teamID: "AB12CD34EF"))
        #expect(team.vendorDisplayName == "Store Vendor Inc")
        #expect(team.vendorKey == "vendor:store vendor inc")
        let sameVendorOtherTeam = AppRecord(url: URL(fileURLWithPath: "/B.app"), allowedRoot: URL(fileURLWithPath: "/"),
                                            name: "B", bundleID: nil, copyright: "© 2025 Store Vendor Inc.",
                                            signing: SigningInfo(status: .developer, teamID: "ZZ99ZZ99ZZ"))
        #expect(sameVendorOtherTeam.vendorKey == team.vendorKey)
        #expect(SigningInfo(status: .adHoc).status.rawValue == "adHoc")
    }

    /// Real signatures on fixture copies of a system binary: Apple → stripped → ad-hoc.
    @Test func readsRealSignatures() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let binary = fx.resolve("/bin-copy/true")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: binary)
        #expect(CodeSigning.read(binary).status == .apple)
        #expect(CodeSigning.read(binary).vendorName == "Apple")

        try codesign(["--remove-signature", binary.path])
        #expect(CodeSigning.read(binary).status == .unsigned)

        try codesign(["--force", "--sign", "-", binary.path])
        #expect(CodeSigning.read(binary).status == .adHoc)

        #expect(CodeSigning.read(fx.resolve("/missing")).status == .unreadable)
    }

    /// Only ever pointed at fixture copies.
    func codesign(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
