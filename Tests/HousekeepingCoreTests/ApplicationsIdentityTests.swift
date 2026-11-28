import Foundation
import Security
import Testing
@testable import HousekeepingCore

extension Fixture {
    /// An app record whose signature is stood in for (fixture bundles are unsigned).
    func appRecord(_ path: String, teamID: String?, groups: [String] = []) -> AppRecord {
        var app = appRecord(path)
        app.signing = SigningInfo(status: .developer, teamID: teamID, applicationGroups: groups)
        return app
    }
}

/// M24b: what an app is known by beyond its bundle ID (groups from the signature, identifiers from
/// inside the bundle), and how the Library is matched against that.
@Suite("ApplicationsIdentity")
struct ApplicationsIdentityTests {
    static func finder(_ fx: Fixture, index: AppIndex? = nil) -> ComponentFinder {
        ComponentFinder(roots: fx.roots, runner: nil, pathGuard: PathGuardTests.makeGuard(fx), index: index)
    }

    func row(_ components: [AppComponent], _ title: String) throws -> AppComponent {
        try #require(components.first { $0.title == title }, "no row titled \(title)")
    }

    // MARK: App groups from the signature

    @Test func groupsComeFromTheSignatureFacts() {
        let facts = CodeSignature.Facts(teamID: "AB12CD34EF", certificateName: "Developer ID Application: Acme (AB12CD34EF)",
                                        informationStatus: errSecSuccess, hasIdentifier: true,
                                        applicationGroups: ["AB12CD34EF.com.acme.shared", "group.com.acme.app"])
        #expect(CodeSigning.info(from: facts).applicationGroups == ["AB12CD34EF.com.acme.shared", "group.com.acme.app"])
        #expect(CodeSigning.info(from: CodeSignature.Facts(createStatus: errSecCSUnsigned)).applicationGroups.isEmpty)
    }

    @Test func safariDeclaresItsGroupsInTheSignature() {
        let safari = URL(fileURLWithPath: "/Applications/Safari.app")
        guard FileManager.default.fileExists(atPath: safari.path) else { return }
        let groups = CodeSigning.read(safari).applicationGroups
        #expect(!groups.isEmpty && groups.allSatisfy { !$0.isEmpty })
    }

    @Test func exactGroupIsSafeUnlessAnotherAppSharesIt() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Chat.app", bundleID: "com.openai.chat")
        for path in ["group.com.openai.chat", "ABCDE12345.com.openai.shared", "ABCDE12345.Other", "ZZZZZ99999.Elsewhere"] {
            try fx.file("~/Library/Group Containers/\(path)/db", bytes: 10)
        }
        let app = fx.appRecord("/Applications/Chat.app", teamID: "ABCDE12345",
                               groups: ["group.com.openai.chat", "ABCDE12345.com.openai.shared"])
        let alone = await Self.finder(fx).components(for: app)
        #expect(try row(alone, "group.com.openai.chat").isRecommended)
        #expect(try row(alone, "ABCDE12345.com.openai.shared").isRecommended)
        // A Team-ID-prefixed folder the signature doesn't name: same developer, review only.
        let other = try row(alone, "ABCDE12345.Other")
        #expect(other.risk == .review && other.detail?.hasSuffix("same developer") == true)
        #expect(!alone.contains { $0.title == "ZZZZZ99999.Elsewhere" })

        // Another installed app declares the same group: never preselected, and the detail says who.
        let index = AppIndex(apps: [
            InstalledApp(name: "ChatGPT", bundleID: "com.openai.chat", url: fx.resolve("/Applications/Chat.app")),
            InstalledApp(name: "Sora", bundleID: "com.openai.sora", url: fx.resolve("/Applications/Sora.app"),
                         groups: ["ABCDE12345.com.openai.shared"]),
        ])
        let shared = await Self.finder(fx, index: index).components(for: app)
        let sharedRow = try row(shared, "ABCDE12345.com.openai.shared")
        #expect(sharedRow.risk == .review && sharedRow.detail?.hasSuffix("shared with Sora") == true)
        #expect(try row(shared, "group.com.openai.chat").isRecommended)
    }

    @Test func unsignedAppsHaveNoGroupsAndNoTeamFallback() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Chat.app", bundleID: "com.openai.chat")
        try fx.file("~/Library/Group Containers/ABCDE12345.Other/db", bytes: 10)
        try fx.file("~/Library/Group Containers/group.com.openai.chat/db", bytes: 10)
        let app = fx.appRecord("/Applications/Chat.app")
        #expect(app.signing.applicationGroups.isEmpty)
        let found = await Self.finder(fx).components(for: app)
        #expect(!found.contains { $0.title == "ABCDE12345.Other" })
        // Known shape, but no signature to confirm it: review, as before.
        #expect(try row(found, "group.com.openai.chat").risk == .review)
    }

    // MARK: UUID-named containers through macOS's own metadata

    static let containerUUID = "7E1F2A3B-4C5D-6E7F-8091-A2B3C4D5E6F7"
    static let metadataFile = ".com.apple.containermanagerd.metadata.plist"

    @Test func uuidContainersAreMatchedThroughMacOSMetadata() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("~/Library/Safari") // a Full Disk Access probe place: granted
        try fx.appBundle("/Applications/Notes.app", bundleID: "com.example.notes")
        try fx.plist("~/Library/Containers/\(Self.containerUUID)/\(Self.metadataFile)", ["MCMMetadataIdentifier": "com.example.notes"])
        try fx.file("~/Library/Containers/\(Self.containerUUID)/Data/x", bytes: 10)
        let orphan = "11111111-2222-3333-4444-555555555555"
        try fx.plist("~/Library/Containers/\(orphan)/\(Self.metadataFile)", ["MCMMetadataIdentifier": "com.gone.app"])
        let unknown = "99999999-8888-7777-6666-555555555555"
        try fx.file("~/Library/Containers/\(unknown)/Data/y", bytes: 10) // no metadata at all

        let found = await Self.finder(fx).components(for: fx.appRecord("/Applications/Notes.app"))
        let container = try row(found, Self.containerUUID)
        #expect(container.isRecommended && container.kind == .containers)
        #expect(container.detail?.hasSuffix("container of com.example.notes") == true)
        #expect(!found.contains { $0.title == orphan || $0.title == unknown })

        // The leftovers scan attributes the orphan the same way; a container without metadata isn't listed.
        let result = await ApplicationsLeftoversTests().scanner(fx, runner: nil).scan()
        let items = result.categories.first { $0.id == LeftoversCatalog.containers.id }?.items ?? []
        #expect(items.map(\.title) == [orphan])
        #expect(items.first?.ownerBundleID == "com.gone.app" && items.first?.risk == .review)
        #expect(items.first?.detail == "container of com.gone.app")
    }

    @Test func containerMetadataIsNotReadWithoutFullDiskAccess() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Notes.app", bundleID: "com.example.notes")
        try fx.plist("~/Library/Containers/\(Self.containerUUID)/\(Self.metadataFile)", ["MCMMetadataIdentifier": "com.example.notes"])
        let found = await Self.finder(fx).components(for: fx.appRecord("/Applications/Notes.app"))
        #expect(!found.contains { $0.title == Self.containerUUID })
    }

    // MARK: Identifiers from inside the bundle

    @Test func helpersInsideTheBundleNameTheirOwnLibraryItems() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let bundle = "/Applications/Dropbox.app"
        try fx.appBundle(bundle, bundleID: "com.getdropbox.dropbox",
                         extra: ["SMPrivilegedExecutables": ["com.dropbox.helper": "identifier com.dropbox.helper", "bad": "x"]])
        try fx.appBundle("\(bundle)/Contents/Helpers/DropboxMacUpdate.app", bundleID: "com.dropbox.DropboxMacUpdate")
        try fx.appBundle("\(bundle)/Contents/XPCServices/Sync.xpc", bundleID: "com.getdropbox.sync")
        try fx.appBundle("\(bundle)/Contents/Library/LoginItems/Launcher.app", bundleID: "com.dropbox.launcher")
        try fx.appBundle("\(bundle)/Contents/PlugIns/Bad.appex", bundleID: "com.apple.Safari") // a crafted plist
        try fx.appBundle("\(bundle)/Contents/PlugIns/Junk.appex", bundleID: "not an id")
        try fx.appBundle("\(bundle)/Contents/PlugIns/Self.appex", bundleID: "com.getdropbox.dropbox")
        try fx.appBundle("\(bundle)/Contents/Frameworks/Deep.framework/Versions/A/Nested.app", bundleID: "com.dropbox.deep")
        try fx.appBundle("/Applications/Other.app", bundleID: "com.other.app")
        try fx.symlink("\(bundle)/Contents/Helpers/Link.app", to: fx.resolve("/Applications/Other.app").path)
        let app = fx.appRecord(bundle)
        #expect(app.componentIdentifiers == ["com.dropbox.DropboxMacUpdate", "com.dropbox.launcher", "com.getdropbox.sync"])
        #expect(app.helperLabels == ["com.dropbox.helper"])

        for path in ["~/Library/HTTPStorages/com.dropbox.DropboxMacUpdate/h", "~/Library/Application Scripts/com.dropbox.launcher/s",
                     "~/Library/Containers/com.getdropbox.sync/Data/x", "~/Library/Containers/com.apple.Safari/Data/x",
                     "~/Library/Caches/com.dropbox.deep/c", "~/Library/Caches/com.other.app/c",
                     "/Library/PrivilegedHelperTools/com.dropbox.helper"] {
            try fx.file(path, bytes: 10)
        }
        _ = try fx.plist("/Library/LaunchDaemons/com.dropbox.helper.plist", ["Label": "com.dropbox.helper"])
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.agent.plist",
                         ["Label": "com.vendor.agent", "AssociatedBundleIdentifiers": ["com.dropbox.launcher"]])
        let found = await Self.finder(fx).components(for: app)
        #expect(try row(found, "com.dropbox.DropboxMacUpdate").isRecommended)
        #expect(try row(found, "com.dropbox.launcher").isRecommended)
        #expect(try row(found, "com.getdropbox.sync").isRecommended)
        #expect(try row(found, "com.dropbox.helper.plist").match == .program)
        #expect(try row(found, "com.vendor.agent.plist").match == .program)
        #expect(try row(found, "com.dropbox.helper").kind == .binaries)
        #expect(!found.contains { ["com.apple.Safari", "com.dropbox.deep", "com.other.app"].contains($0.title) })
    }

    @Test func helperIdentifiersAreOwnedInTheLeftoversScan() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Dropbox.app", bundleID: "com.getdropbox.dropbox")
        try fx.appBundle("/Applications/Dropbox.app/Contents/Helpers/DropboxMacUpdate.app", bundleID: "com.dropbox.DropboxMacUpdate")
        try fx.appBundle("/Applications/Dropbox.app/Contents/XPCServices/Shared.xpc", bundleID: "org.shared.updater")
        try fx.appBundle("/Applications/Paper.app", bundleID: "com.dropbox.paper")
        try fx.appBundle("/Applications/Paper.app/Contents/XPCServices/Shared.xpc", bundleID: "org.shared.updater")
        for path in ["~/Library/HTTPStorages/com.dropbox.DropboxMacUpdate/h", "~/Library/Caches/org.shared.updater/c",
                     "~/Library/Caches/com.gone.app/c"] {
            try fx.file(path, bytes: 10)
        }
        let result = await ApplicationsLeftoversTests().scanner(fx, runner: nil).scan()
        let left = result.categories.filter { $0.info.group == LeftoversCatalog.leftovers }.flatMap(\.items).map(\.title)
        #expect(Set(left) == ["com.gone.app"])

        // Both apps declare org.shared.updater: each sees it as shared with the other, never preselected.
        let finder = Self.finder(fx)
        let dropbox = await finder.components(for: fx.appRecord("/Applications/Dropbox.app"))
        let paper = await finder.components(for: fx.appRecord("/Applications/Paper.app"))
        let fromDropbox = try row(dropbox, "org.shared.updater")
        let fromPaper = try row(paper, "org.shared.updater")
        #expect(fromDropbox.risk == .review && fromDropbox.detail?.hasSuffix("shared with Paper") == true)
        #expect(fromPaper.risk == .review && fromPaper.detail?.hasSuffix("shared with Dropbox") == true)
        #expect(try row(dropbox, "com.dropbox.DropboxMacUpdate").isRecommended)
    }

    // MARK: Exact-leaf probes under vendor folders

    func at(_ components: [AppComponent], _ fx: Fixture, _ path: String) -> AppComponent? {
        components.first { $0.url?.path == fx.resolve(path).path }
    }

    @Test func vendorFoldersAreProbedForTheAppsOwnLeafNeverListed() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Google Chrome.app", bundleID: "com.google.Chrome",
                         extra: ["CFBundleName": "Chrome", "CFBundleDisplayName": "Google Chrome"])
        for path in ["~/Library/Application Support/Google/Chrome/Default/History",
                     "~/Library/Application Support/Google/GoogleUpdater/x",
                     "~/Library/Application Support/Google/com.google.Chrome/y",
                     "~/Library/Application Support/Google/Chromium/z",
                     "~/Library/Application Support/Chrome/Chrome/nested",
                     "~/Library/Application Support/Locked/Chrome/v",
                     "/Library/Application Support/Google/Chrome/system"] {
            try fx.file(path, bytes: 10)
        }
        fx.lock(fx.resolve("~/Library/Application Support/Locked"))
        let found = await Self.finder(fx).components(for: fx.appRecord("/Applications/Google Chrome.app"))

        let chrome = try #require(at(found, fx, "~/Library/Application Support/Google/Chrome"))
        #expect(chrome.kind == .supportingFiles && chrome.risk == .review && chrome.match == .name && chrome.canTrash)
        #expect(chrome.title == "Chrome" && chrome.detail?.hasSuffix("inside Google, shared with other Google apps") == true)
        #expect(chrome.allowedRoot?.path == fx.resolve("~/Library/Application Support").path)
        #expect(chrome.allocatedSize >= 10)
        #expect(at(found, fx, "~/Library/Application Support/Google/com.google.Chrome")?.risk == .review)
        let system = try #require(at(found, fx, "/Library/Application Support/Google/Chrome"))
        #expect(!system.canTrash && system.detail?.contains("inside Google") == true)
        // The vendor folder itself, its other children, the probe inside an already matched folder and a
        // folder that can't be entered are never offered.
        for path in ["~/Library/Application Support/Google", "~/Library/Application Support/Google/GoogleUpdater",
                     "~/Library/Application Support/Google/Chromium", "~/Library/Application Support/Chrome/Chrome",
                     "~/Library/Application Support/Locked/Chrome", "~/Library/Application Support/Locked"] {
            #expect(at(found, fx, path) == nil, "\(path) was offered")
        }
        #expect(at(found, fx, "~/Library/Application Support/Chrome")?.match == .name)
    }

    // MARK: Small guards

    @Test func guardRules() {
        // `id-` is a child separator like `id.` (com.1password.1password-launcher); siblings still aren't.
        #expect(ComponentMatcher.belongs("com.1password.1password-launcher", to: "com.1password.1password"))
        #expect(!ComponentMatcher.belongs("com.example.notesplus", to: "com.example.notes"))
        // A 10-character Team ID in front of the app's own bundle ID isn't part of the name its files carry.
        #expect(ComponentMatcher.strippingTeamIDPrefix("ABCDE12345.com.vendor.app") == "com.vendor.app")
        #expect(ComponentMatcher.strippingTeamIDPrefix("com.vendor.app") == nil)
        #expect(ComponentMatcher.strippingTeamIDPrefix("abcde12345.com.vendor.app") == nil)
        #expect(ComponentMatcher.strippingTeamIDPrefix("ABCDE12345") == nil)
        let app = AppRecord(url: URL(fileURLWithPath: "/Applications/X.app"), allowedRoot: URL(fileURLWithPath: "/Applications"),
                            name: "X", bundleID: "ABCDE12345.com.vendor.app")
        #expect(app.identifiers == ["ABCDE12345.com.vendor.app", "com.vendor.app"])
        // Shared Library folders are never claimed by an app that happens to carry their name.
        #expect(!ComponentMatcher.nameMatches("Fonts", names: ["Fonts"]))
        #expect(!ComponentMatcher.nameMatches("CrashReporter", names: ["crashreporter"]))
        #expect(ComponentMatcher.nameMatches("Fontastic", names: ["Fontastic"]))
    }

    @Test func dashedChildrenAreOwnedInTheIndexToo() {
        let index = AppIndex(apps: [InstalledApp(name: "1Password", bundleID: "com.1password.1password",
                                                 url: URL(fileURLWithPath: "/Applications/1Password.app"))])
        #expect(index.owner(forFolderName: "com.1password.1password-launcher")?.name == "1Password")
        #expect(index.owner(forFolderName: "com.1password.1password-launcher.plist")?.name == "1Password")
        #expect(index.owner(forFolderName: "com.1password.1passwordx") == nil)
    }

    @Test func sharedFolderNamesAreNeverClaimed() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Fonts.app", bundleID: "com.example.fonts")
        try fx.file("~/Library/Application Support/Fonts/f", bytes: 10)
        try fx.file("~/Library/Application Support/Adobe/Fonts/g", bytes: 10)
        try fx.file("~/Library/Caches/Fonts/h", bytes: 10)
        let found = await Self.finder(fx).components(for: fx.appRecord("/Applications/Fonts.app"))
        #expect(found.map(\.kind) == [.binaries])
    }
}

/// M24b review: the shared-owner checks reach launchd jobs, frameworks never own anything, and "same developer"
/// stops at another installed app's data.
extension ApplicationsIdentityTests {
    @Test func launchJobsGetTheSameSharedOwnerChecksAsIdentifiers() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Dropbox.app", bundleID: "com.getdropbox.dropbox")
        try fx.appBundle("/Applications/Dropbox.app/Contents/XPCServices/Shared.xpc", bundleID: "org.shared.updater")
        try fx.appBundle("/Applications/Paper.app", bundleID: "com.dropbox.paper")
        try fx.appBundle("/Applications/Paper.app/Contents/XPCServices/Shared.xpc", bundleID: "org.shared.updater")
        try fx.appBundle("/Applications/Notes.app", bundleID: "com.example.notes")
        try fx.appBundle("/Applications/Notes Pro.app", bundleID: "com.example.notes.pro")
        _ = try fx.plist("~/Library/LaunchAgents/org.shared.updater.plist", ["Label": "org.shared.updater"])
        _ = try fx.plist("~/Library/LaunchAgents/com.example.notes.pro.agent.plist", ["Label": "com.example.notes.pro.agent"])
        _ = try fx.plist("~/Library/LaunchAgents/com.example.notes.agent.plist", ["Label": "com.example.notes.agent"])
        let finder = Self.finder(fx)
        let dropbox = await finder.components(for: fx.appRecord("/Applications/Dropbox.app"))
        let shared = try row(dropbox, "org.shared.updater.plist")
        #expect(shared.risk == .review && shared.detail?.hasSuffix("shared with Paper") == true)
        let notes = await finder.components(for: fx.appRecord("/Applications/Notes.app"))
        #expect(try row(notes, "com.example.notes.agent.plist").isRecommended)
        #expect(!notes.contains { $0.title == "com.example.notes.pro.agent.plist" }) // Notes Pro's, not Notes'
        let pro = await finder.components(for: fx.appRecord("/Applications/Notes Pro.app"))
        #expect(try row(pro, "com.example.notes.pro.agent.plist").isRecommended)
    }

    @Test func frameworksMakeAnAppAClaimantButNeverAnOwner() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/KiCad.app", bundleID: "org.kicad.kicad")
        _ = try fx.plist("/Applications/KiCad.app/Contents/Frameworks/Python.framework/Resources/Info.plist",
                         ["CFBundleIdentifier": "org.python.python"])
        try fx.file("~/Library/Preferences/org.python.python.plist", bytes: 10)
        let app = fx.appRecord("/Applications/KiCad.app")
        #expect(!app.identifiers.contains("org.python.python"))
        let found = await Self.finder(fx).components(for: app)
        #expect(!found.contains { $0.title == "org.python.python.plist" })
        let index = AppIndex.scan(fx.roots, deep: true)
        #expect(index.otherClaimant(of: "org.python.python", excluding: "com.other")?.bundleID == "org.kicad.kicad")
    }

    @Test func sameDeveloperStopsAtAnotherInstalledAppsData() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.appBundle("/Applications/Word.app", bundleID: "com.microsoft.Word")
        try fx.appBundle("/Applications/Excel.app", bundleID: "com.microsoft.Excel")
        for path in ["~/Library/Group Containers/UBF8T346G9.com.microsoft.Excel/db",
                     "~/Library/Group Containers/UBF8T346G9.Office/db"] {
            try fx.file(path, bytes: 10)
        }
        let word = fx.appRecord("/Applications/Word.app", teamID: "UBF8T346G9")
        let found = await Self.finder(fx).components(for: word)
        #expect(!found.contains { $0.title == "UBF8T346G9.com.microsoft.Excel" }) // Excel's
        let office = try row(found, "UBF8T346G9.Office")
        #expect(office.risk == .review && office.detail?.hasSuffix("same developer") == true)
    }
}
