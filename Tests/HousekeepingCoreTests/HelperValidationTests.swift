import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// Shared set-up for the helper tests: a fixture tree whose home is "the requesting user" with a `~/.Trash`.
extension Fixture {
    var requester: HelperRequester { HelperRequester(uid: getuid(), home: home) }

    var helperValidator: HelperValidator {
        HelperValidator(roots: roots, appBundle: resolve("/Applications/Housekeeper.app"))
    }

    func validate(_ operation: HelperOperation) -> Result<ValidatedOperation, HelperRefusal> {
        helperValidator.validate(operation, for: requester)
    }

    func path(_ relative: String) -> String { resolve(relative).path }
}

extension Result {
    var isRefused: Bool { if case .failure = self { true } else { false } }
}

@Suite("HelperValidation")
struct HelperValidationTests {
    // MARK: moveToTrash

    @Test(arguments: ["/Library/Caches", "/Library/Logs", "/private/var/log"])
    func directChildrenOfFileRootsAreAccepted(_ root: String) throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("\(root)/com.example.thing/blob", bytes: 2_000)
        let result = fx.validate(.moveToTrash(path: fx.path("\(root)/com.example.thing"), allowedRoot: fx.path(root)))
        guard case .success(.move(let plan)) = result else { Issue.record("expected a move, got \(result)"); return }
        #expect(plan.location == fx.path("\(root)/com.example.thing"))
        #expect(plan.root == fx.path(root))
        #expect(plan.kind == .files)
    }

    @Test(arguments: ["~/Library/Caches", "/Library", "/", "/tmp", "/Library/Application Support", "/System/Library/Caches",
                      "/usr/local", "~", "/Users"])
    func rootsOutsideTheAllowListAreRefused(_ root: String) throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("\(root)/victim/blob")
        #expect(fx.validate(.moveToTrash(path: fx.path("\(root)/victim"), allowedRoot: fx.path(root))).isRefused)
    }

    @Test func allowedRootIsResolvedBeforeMatching() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/Library/Preferences/com.example.plist")
        try fx.file("/Library/Caches/item")
        let sneaky = fx.path("/Library/Caches") + "/../Preferences"
        #expect(fx.validate(.moveToTrash(path: fx.path("/Library/Preferences/com.example.plist"), allowedRoot: sneaky)).isRefused)
        let dotted = fx.path("/Library/Caches") + "/./"
        #expect(!fx.validate(.moveToTrash(path: fx.path("/Library/Caches/item"), allowedRoot: dotted)).isRefused)
        #expect(fx.validate(.moveToTrash(path: fx.path("/Library/Caches/item"), allowedRoot: "Library/Caches")).isRefused)
        #expect(fx.validate(.moveToTrash(path: "Library/Caches/item", allowedRoot: fx.path("/Library/Caches"))).isRefused)
    }

    @Test func aSymlinkedRootIsNeverUsed() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/elsewhere/precious")
        try fx.dir("/Library")
        try fx.symlink("/Library/Logs", to: fx.path("/elsewhere"))
        #expect(fx.validate(.moveToTrash(path: fx.path("/Library/Logs/precious"), allowedRoot: fx.path("/Library/Logs"))).isRefused)
        #expect(HelperAllowList.root(for: fx.path("/elsewhere"), roots: fx.roots) == nil)
    }

    @Test func symlinkEscapesAreRefused() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/outside/precious.txt")
        try fx.file("/System/Library/Kernel/kernel")
        try fx.dir("/Library/Caches")
        try fx.symlink("/Library/Caches/escape", to: fx.path("/outside"))
        try fx.symlink("/Library/Caches/system", to: fx.path("/System/Library"))
        try fx.symlink("/Library/Caches/dangling", to: fx.path("/nowhere"))
        let caches = fx.path("/Library/Caches")
        for name in ["escape", "system", "dangling"] {
            #expect(fx.validate(.moveToTrash(path: "\(caches)/\(name)", allowedRoot: caches)).isRefused, "\(name)")
        }
        // Through a symlinked parent: the real location is outside the root.
        #expect(fx.validate(.moveToTrash(path: "\(caches)/escape/precious.txt", allowedRoot: caches)).isRefused)
        #expect(fx.validate(.moveToTrash(path: "\(caches)/../../System/Library/Kernel", allowedRoot: caches)).isRefused)
    }

    @Test func rootItselfNestedAndMissingItemsAreRefused() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/Library/Caches/outer/inner/blob")
        let caches = fx.path("/Library/Caches")
        #expect(fx.validate(.moveToTrash(path: caches, allowedRoot: caches)).isRefused)
        #expect(fx.validate(.moveToTrash(path: "\(caches)/outer/inner", allowedRoot: caches)).isRefused)
        #expect(fx.validate(.moveToTrash(path: "\(caches)/missing", allowedRoot: caches)).isRefused)
    }

    @Test func photosLibrariesAreRefusedAlsoInsideFolders() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/Library/Caches/Old.photoslibrary/database/Photos.sqlite")
        try fx.file("/Library/Caches/holder/Family.photoslibrary/database/Photos.sqlite")
        let caches = fx.path("/Library/Caches")
        #expect(fx.validate(.moveToTrash(path: "\(caches)/Old.photoslibrary", allowedRoot: caches)).isRefused)
        #expect(fx.validate(.moveToTrash(path: "\(caches)/holder", allowedRoot: caches)).isRefused)
    }

    @Test func theRequestersProtectedFoldersStayDenied() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let pathGuard = fx.helperValidator.pathGuard(for: fx.requester)
        for (relative, rule) in [("Library/Keychains/login.keychain-db", "~/Library/Keychains"),
                                 ("Library/Mail/V10/x", "~/Library/Mail"), ("Library/Messages/chat.db", "~/Library/Messages"),
                                 ("Library/Mobile Documents/doc", "~/Library/Mobile Documents")] {
            try fx.file("~/\(relative)")
            #expect(throws: PathGuardError.denied(path: fx.path("~/\(relative)"), rule: rule)) {
                try pathGuard.validate(fx.resolve("~/\(relative)"), within: fx.resolve("~/Library"))
            }
        }
    }

    @Test func applicationsAcceptOnlyAppBundles() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/Applications/Tool.app/Contents/Info.plist")
        try fx.file("/Applications/Utilities/Probe.app/Contents/Info.plist")
        try fx.file("/Applications/Tool.app/Contents/Helpers/Inner.app/Contents/Info.plist")
        try fx.file("/Applications/notes.txt")
        try fx.file("/Applications/Fake.app")
        try fx.file("/Applications/Housekeeper.app/Contents/Info.plist")
        try fx.file("/elsewhere/Real.app/Contents/Info.plist")
        try fx.symlink("/Applications/Link.app", to: fx.path("/elsewhere/Real.app"))
        let apps = fx.path("/Applications")
        #expect(!fx.validate(.moveToTrash(path: "\(apps)/Tool.app", allowedRoot: apps)).isRefused)
        #expect(!fx.validate(.moveToTrash(path: "\(apps)/Utilities/Probe.app", allowedRoot: apps)).isRefused)
        for refused in ["Tool.app/Contents/Helpers/Inner.app", "notes.txt", "Fake.app", "Housekeeper.app", "Link.app", "Utilities"] {
            #expect(fx.validate(.moveToTrash(path: "\(apps)/\(refused)", allowedRoot: apps)).isRefused, "\(refused)")
        }
    }

    @Test(arguments: ["/Library/LaunchDaemons", "/Library/LaunchAgents"])
    func launchdFoldersAcceptOnlyPlainPlists(_ root: String) throws {
        let fx = try Fixture(); defer { fx.remove() }
        _ = try fx.plist("\(root)/com.example.job.plist", ["Label": "com.example.job"])
        try fx.dir("\(root)/folder.plist")
        try fx.file("\(root)/notes.txt")
        try fx.symlink("\(root)/link.plist", to: fx.path("\(root)/com.example.job.plist"))
        let folder = fx.path(root)
        #expect(!fx.validate(.moveToTrash(path: "\(folder)/com.example.job.plist", allowedRoot: folder)).isRefused)
        for refused in ["folder.plist", "notes.txt", "link.plist"] {
            #expect(fx.validate(.moveToTrash(path: "\(folder)/\(refused)", allowedRoot: folder)).isRefused, "\(refused)")
        }
    }

    // MARK: restore

    @Test func restoreToAFreeSpotIsAccepted() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("/Library/Caches")
        try fx.file("~/.Trash/com.example.thing 2/blob")
        let result = fx.validate(.restore(trashed: fx.path("~/.Trash/com.example.thing 2"),
                                          original: fx.path("/Library/Caches/com.example.thing"),
                                          allowedRoot: fx.path("/Library/Caches")))
        guard case .success(.restore(let plan)) = result else { Issue.record("expected a restore, got \(result)"); return }
        #expect(plan.trashed == fx.path("~/.Trash/com.example.thing 2"))
        #expect(plan.destination == fx.path("/Library/Caches/com.example.thing"))
    }

    @Test func restoreRefusals() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/Library/Caches/occupied")
        try fx.file("/Library/Caches/sub/x")
        try fx.dir("/Library/Preferences")
        try fx.file("~/.Trash/item")
        try fx.file("~/.Trash/folder/nested")
        try fx.dir("/Applications")
        let caches = fx.path("/Library/Caches")
        let trashed = fx.path("~/.Trash/item")
        let cases: [(String, String, String, String)] = [
            ("trashed outside the Trash", fx.path("/Library/Caches/occupied"), "\(caches)/free", caches),
            ("trashed nested in the Trash", fx.path("~/.Trash/folder/nested"), "\(caches)/free", caches),
            ("trashed missing", fx.path("~/.Trash/missing"), "\(caches)/free", caches),
            ("original occupied", trashed, "\(caches)/occupied", caches),
            ("original folder missing", trashed, "\(caches)/gone/item", caches),
            ("original outside the root", trashed, fx.path("/Library/Preferences/item"), caches),
            ("original escapes with ..", trashed, "\(caches)/../Preferences/item", caches),
            ("original nested in the root", trashed, "\(caches)/sub/item", caches),
            ("root not allow-listed", trashed, fx.path("~/Library/item"), fx.path("~/Library")),
            ("photos library", trashed, "\(caches)/Old.photoslibrary", caches),
            ("own app bundle", trashed, fx.path("/Applications/Housekeeper.app"), fx.path("/Applications")),
            ("relative path", "item", "\(caches)/free", caches),
        ]
        for (label, trashedPath, original, root) in cases {
            #expect(fx.validate(.restore(trashed: trashedPath, original: original, allowedRoot: root)).isRefused, "\(label)")
        }
    }

    @Test func restoreRefusesASymlinkedTrash() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("/Library/Caches")
        try fx.file("/decoy/item")
        try fx.symlink("~/.Trash", to: fx.path("/decoy"))
        #expect(fx.validate(.restore(trashed: fx.path("~/.Trash/item"), original: fx.path("/Library/Caches/item"),
                                     allowedRoot: fx.path("/Library/Caches"))).isRefused)
    }

    // MARK: launchd

    @Test func bootoutTargetsFollowTheFolder() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let daemon = try fx.plist("/Library/LaunchDaemons/com.example.daemon.plist", ["Label": "com.example.daemon"])
        let agent = try fx.plist("/Library/LaunchAgents/com.example.agent.plist", ["Label": "com.example.agent"])
        guard case .success(.bootoutAndTrash(let daemonTarget, let daemonPlan)) =
                fx.validate(.bootoutAndTrashLaunchDaemon(label: "com.example.daemon", plist: daemon.path)),
              case .success(.bootoutAndTrash(let agentTarget, _)) =
                fx.validate(.bootoutAndTrashLaunchDaemon(label: "com.example.agent", plist: agent.path)) else {
            Issue.record("expected both to validate"); return
        }
        #expect(daemonTarget == "system/com.example.daemon")
        #expect(daemonPlan.kind == .launchDaemons)
        #expect(agentTarget == "gui/\(getuid())/com.example.agent")
    }

    @Test(arguments: ["", "a;b", "../evil", "com.apple.mdworker", "-x", "a b", "a/b", "x..y", "$(id)", "é.job",
                      String(repeating: "a", count: 256)])
    func badLabelsAreRefused(_ label: String) throws {
        let fx = try Fixture(); defer { fx.remove() }
        let plist = try fx.plist("/Library/LaunchDaemons/job.plist", ["Label": label])
        #expect(fx.validate(.bootoutAndTrashLaunchDaemon(label: label, plist: plist.path)).isRefused)
    }

    @Test func bootoutRefusals() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let daemon = try fx.plist("/Library/LaunchDaemons/com.example.daemon.plist", ["Label": "com.example.daemon"])
        let cached = try fx.plist("/Library/Caches/com.example.daemon.plist", ["Label": "com.example.daemon"])
        let mine = try fx.plist("~/Library/LaunchAgents/com.example.daemon.plist", ["Label": "com.example.daemon"])
        let garbage = try fx.file("/Library/LaunchDaemons/com.example.garbage.plist", contents: Data("nope".utf8))
        #expect(fx.validate(.bootoutAndTrashLaunchDaemon(label: "com.example.other", plist: daemon.path)).isRefused)
        #expect(fx.validate(.bootoutAndTrashLaunchDaemon(label: "com.example.daemon", plist: cached.path)).isRefused)
        #expect(fx.validate(.bootoutAndTrashLaunchDaemon(label: "com.example.daemon", plist: mine.path)).isRefused)
        #expect(fx.validate(.bootoutAndTrashLaunchDaemon(label: "com.example.garbage", plist: garbage.path)).isRefused)
        #expect(fx.validate(.bootoutAndTrashLaunchDaemon(label: "com.example.daemon", plist: "relative.plist")).isRefused)
    }

    // MARK: Commands and strings

    @Test func fixedCommandsAreExact() throws {
        let fx = try Fixture(); defer { fx.remove() }
        #expect(try fx.validate(.flushDNS).get() == .run([
            SystemCommand("/usr/bin/dscacheutil", ["-flushcache"]), SystemCommand("/usr/bin/killall", ["-HUP", "mDNSResponder"])]))
        #expect(try fx.validate(.reindexSpotlight).get() == .run([SystemCommand("/usr/bin/mdutil", ["-E", "/"])]))
        #expect(try fx.validate(.purgeMemory).get() == .run([SystemCommand("/usr/sbin/purge", [])]))
        #expect(try fx.validate(.thinLocalSnapshots(bytes: 10_000_000_000)).get()
                == .run([SystemCommand("/usr/bin/tmutil", ["thinlocalsnapshots", "/", "10000000000", "4"])]))
        #expect(try fx.validate(.forgetPackageReceipt(id: "com.example.tool.pkg")).get()
                == .run([SystemCommand("/usr/sbin/pkgutil", ["--forget", "com.example.tool.pkg"])]))
        #expect(try fx.validate(.removeWiFiNetwork(ssid: "Café Wi-Fi")).get() == .removeWiFi(ssid: "Café Wi-Fi"))
    }

    @Test(arguments: ["", "-rf", "a b", "a;b", "$(reboot)", "com.apple.pkg.Core", "x/../y", "é.pkg", "pkg\n",
                      String(repeating: "a", count: 201)])
    func badReceiptIDsAreRefused(_ id: String) throws {
        let fx = try Fixture(); defer { fx.remove() }
        #expect(fx.validate(.forgetPackageReceipt(id: id)).isRefused)
    }

    @Test(arguments: [Int64(0), -1, MaintenancePlanner.thinEverything + 1, .max, .min])
    func thinAmountsOutOfRangeAreRefused(_ bytes: Int64) throws {
        let fx = try Fixture(); defer { fx.remove() }
        #expect(fx.validate(.thinLocalSnapshots(bytes: bytes)).isRefused)
    }

    @Test(arguments: ["", String(repeating: "é", count: 17), "a\nb", "a\u{0}b", "-evil", "tab\there", "bell\u{7}",
                      "del\u{7F}", String(repeating: "x", count: 33)])
    func badSSIDsAreRefused(_ ssid: String) throws {
        let fx = try Fixture(); defer { fx.remove() }
        #expect(fx.validate(.removeWiFiNetwork(ssid: ssid)).isRefused)
    }

    @Test func goodStringsAreAccepted() {
        #expect(HelperValidation.isValidSSID("Home"))
        #expect(HelperValidation.isValidSSID("Ivy's iPhone"))
        #expect(HelperValidation.isValidSSID(String(repeating: "x", count: 32)))
        #expect(HelperValidation.isValidLabel("com.example.helper-2_x"))
        #expect(HelperValidation.isValidReceipt("org.vendor.tool-2_x"))
        #expect(HelperValidation.isValidThinAmount(MaintenancePlanner.thinEverything))
    }
}
