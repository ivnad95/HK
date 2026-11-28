import AppKit
import Foundation
import Testing
@testable import HousekeepingCore

/// Finder Services requests, the Info.plist fragment that declares them, the Shortcuts app list
/// and the free-space report.
@Suite("IntegrationsServices")
struct IntegrationsServiceTests {
    // MARK: Requests

    @Test func disabledIntegrationIgnoresEveryRequest() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let folder = try fx.dir("~/Projects")
        for service in FinderService.allCases {
            #expect(FinderServiceDecision.decide(userData: service.rawValue, urls: [folder], enabled: false,
                                                 roots: fx.roots) == .ignored)
        }
    }

    @Test func foldersOpenSpaceLensAndDuplicates() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let folder = try fx.dir("~/Projects")
        for service in [FinderService.spaceLens, .duplicates] {
            let decision = FinderServiceDecision.decide(userData: service.rawValue, urls: [folder], enabled: true, roots: fx.roots)
            #expect(decision == .openFolder(service, URL(fileURLWithPath: folder.path, isDirectory: true)))
        }
    }

    @Test func appsOpenTheUninstallerAndReportTheRest() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        let stray = try fx.appBundle("~/Downloads/Setup.app", bundleID: "com.example.setup")
        let decision = FinderServiceDecision.decide(userData: "uninstall", urls: [app, stray], enabled: true, roots: fx.roots)
        #expect(decision == .openApps([URL(fileURLWithPath: app.path, isDirectory: true)],
                                      refused: [.notInApplications(stray.path)]))
        let none = FinderServiceDecision.decide(userData: "uninstall", urls: [stray], enabled: true, roots: fx.roots)
        #expect(none == .refused(.uninstall, [.notInApplications(stray.path)]))
    }

    @Test func wrongKindsAndUnknownServicesAreRefused() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let folder = try fx.dir("~/Projects")
        let app = try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        #expect(FinderServiceDecision.decide(userData: "uninstall", urls: [folder], enabled: true, roots: fx.roots)
                == .refused(.uninstall, [.notAnApp(folder.path)]))
        #expect(FinderServiceDecision.decide(userData: "space-lens", urls: [app], enabled: true, roots: fx.roots)
                == .refused(.spaceLens, [.notAFolder(app.path)]))
        #expect(FinderServiceDecision.decide(userData: "empty-trash", urls: [folder], enabled: true, roots: fx.roots)
                == .unknownService("empty-trash"))
        #expect(FinderServiceDecision.decide(userData: nil, urls: [folder], enabled: true, roots: fx.roots)
                == .unknownService(""))
    }

    @Test func unresolvableReferencesAndNonFilesAreDroppedNeverReadAsRoot() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let folder = try fx.dir("~/Projects")
        // Built the way the provider gets it: an NSURL from the pasteboard, bridged to URL.
        let reference = try #require(NSURL(string: "file:///.file/id=1.2/"))
        #expect(reference.isFileReferenceURL())
        let dangling = reference as URL
        #expect(dangling.path.isEmpty)
        let urls = FinderServiceDecision.fileURLs([dangling, URL(string: "https://example.com")!, folder])
        #expect(urls.map(\.path) == [folder.path])
        // Even without the decision's clean-up, an empty path never becomes "/".
        let real = Roots.system // refused before any path is touched
        #expect(IntegrationTargets(roots: real).folder(from: [dangling]) == .failure(.nothingReceived))
        #expect(IntegrationTargets(roots: real).apps(from: [dangling]).refused == [.nothingReceived])
        for service in FinderService.allCases {
            let decision = FinderServiceDecision.decide(userData: service.rawValue, urls: [dangling], enabled: true, roots: real)
            #expect(decision == .refused(service, [.nothingReceived]))
        }
    }

    /// The same read the provider does, on a private uniquely named pasteboard (released after).
    @Test @MainActor func pasteboardRoundTripReachesTheDecision() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        let folder = try fx.dir("~/Projects")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        #expect(pasteboard.writeObjects([app as NSURL, folder as NSURL]))
        pasteboard.setString("not a file", forType: .string)
        let read = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        #expect(read.count == 2)
        let decision = FinderServiceDecision.decide(userData: "uninstall", urls: read, enabled: true, roots: fx.roots)
        #expect(decision == .openApps([URL(fileURLWithPath: app.path, isDirectory: true)], refused: [.notAnApp(folder.path)]))
    }

    // MARK: Info.plist fragment

    static var fragment: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Info.d/20-services.plist")
    }

    @Test func infoPlistFragmentMatchesTheServices() throws {
        let data = try Data(contentsOf: Self.fragment)
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(Set(plist.keys) == ["NSServices"])
        let services = try #require(plist["NSServices"] as? [[String: Any]])
        #expect(services.count == FinderService.allCases.count)
        for service in FinderService.allCases {
            let entry = try #require(services.first { $0["NSUserData"] as? String == service.rawValue })
            #expect(entry["NSMessage"] as? String == FinderService.message)
            #expect(entry["NSPortName"] as? String == FinderService.portName)
            #expect((entry["NSMenuItem"] as? [String: String])?["default"] == service.menuTitle)
            #expect(entry["NSSendFileTypes"] as? [String] == [service.sendFileType])
            #expect(entry["NSRequiredContext"] is [String: Any])
            // File services only: no text or other pasteboard types, and nothing comes back.
            #expect(entry["NSSendTypes"] == nil && entry["NSReturnTypes"] == nil)
        }
    }

    // MARK: Shortcuts app list

    func catalog(_ fx: Fixture) -> ShortcutAppCatalog {
        var catalog = ShortcutAppCatalog(roots: fx.roots)
        catalog.ownBundleID = "app.housekeeping.mac"
        catalog.ownBundleURL = nil
        return catalog
    }

    @Test func catalogListsWhatTheUninstallerLists() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        try fx.appBundle("/Applications/Utilities/Sketchpad.app", bundleID: "net.sketchpad.mac")
        try fx.appBundle("~/Applications/Tunebox.app", bundleID: "com.tunebox.player")
        try fx.appBundle("/Applications/Housekeeper.app", bundleID: "app.housekeeping.mac")
        try fx.file("/Applications/NoPlist.app/Contents/Resources/x", bytes: 10)
        try fx.appBundle("/elsewhere/Real.app", bundleID: "com.example.real")
        try fx.symlink("/Applications/Linked.app", to: fx.resolve("/elsewhere/Real.app").path)
        try fx.appBundle("/Applications/.Hidden.app", bundleID: "com.example.hidden")
        try fx.file("/Applications/notes.txt", bytes: 10)

        let apps = catalog(fx).list()
        #expect(apps.map(\.name) == ["Housekeeper", "Inkwell", "NoPlist", "Sketchpad", "Tunebox"])
        #expect(apps.first { $0.name == "Inkwell" }?.bundleID == "com.inkwell.editor")
        #expect(apps.first { $0.name == "NoPlist" }?.bundleID == nil)
        #expect(apps.first { $0.name == "Housekeeper" }?.lockReason == "This is Housekeeper")
        #expect(apps.filter { $0.lockReason != nil }.count == 1)
        // Every listed app is one the uninstaller (and the target parser) accepts.
        let accepted = IntegrationTargets(roots: fx.roots).apps(from: apps.map(\.url))
        #expect(accepted.accepted.count == apps.count && accepted.refused.isEmpty)
    }

    @Test func catalogHandlesMissingAndUnreadableFolders() throws {
        let fx = try Fixture(); defer { fx.remove() }
        #expect(catalog(fx).list().isEmpty) // no Applications folders at all
        try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        let personal = try fx.dir("~/Applications")
        fx.lock(personal)
        #expect(catalog(fx).list().map(\.name) == ["Inkwell"])
    }

    @Test func searchMatchesNamesAndBundleIDsPrefixFirst() {
        let apps = [ShortcutApp(url: URL(fileURLWithPath: "/Applications/Inkwell.app"), name: "Inkwell", bundleID: "com.inkwell.editor"),
                    ShortcutApp(url: URL(fileURLWithPath: "/Applications/Pinkie.app"), name: "Pinkie", bundleID: "org.pinkie"),
                    ShortcutApp(url: URL(fileURLWithPath: "/Applications/Tunebox.app"), name: "Tunebox", bundleID: "com.tunebox.player")]
        #expect(ShortcutAppCatalog.search("ink", in: apps).map(\.name) == ["Inkwell", "Pinkie"])
        #expect(ShortcutAppCatalog.search("TUNEBOX.player", in: apps).map(\.name) == ["Tunebox"])
        #expect(ShortcutAppCatalog.search("  ", in: apps).count == 3)
        #expect(ShortcutAppCatalog.search("zzz", in: apps).isEmpty)
    }

    @Test func catalogIsReadOnly() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        try fx.appBundle("/Applications/Utilities/Sketchpad.app", bundleID: "net.sketchpad.mac")
        let before = try IntegrationsTargetTests.snapshot(fx.root)
        _ = catalog(fx).list()
        #expect(try IntegrationsTargetTests.snapshot(fx.root) == before)
    }

    // MARK: Free space

    @Test func freeSpaceReadsTheRootVolume() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let report = try #require(FreeSpaceReport.read(roots: fx.roots))
        #expect(report.total > 0 && report.available >= 0 && report.available <= report.total)
        #expect(!report.volumeName.isEmpty)
    }

    @Test func freeSpaceSummary() {
        let report = FreeSpaceReport(volumeName: "Macintosh HD", available: 142_300_000_000, total: 494_400_000_000)
        #expect(report.summary == "142.3 GB available on Macintosh HD (of 494.4 GB)")
    }
}
