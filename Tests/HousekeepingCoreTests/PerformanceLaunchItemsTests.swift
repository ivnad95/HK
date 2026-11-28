import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Performance · launch items")
struct PerformanceLaunchItemsTests {
    // MARK: Plist parsing

    @Test func parsesProgramArgumentsKeepAliveAndAssociatedApps() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "Label": "com.vendor.agent",
            "ProgramArguments": ["/Applications/Vendor.app/Contents/MacOS/agent", "--daemon"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "AssociatedBundleIdentifiers": "com.vendor.app",
        ] as [String: Any], format: .xml, options: 0)
        let plist = try #require(LaunchPlist.parse(data))
        #expect(plist.label == "com.vendor.agent")
        #expect(plist.program == "/Applications/Vendor.app/Contents/MacOS/agent")
        #expect(plist.runAtLoad && plist.keepAlive && !plist.disabledKey)
        #expect(plist.associatedBundleIDs == ["com.vendor.app"])
        #expect(plist.target == .binary("/Applications/Vendor.app/Contents/MacOS/agent"))
    }

    @Test func programKeyWinsOverArguments() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "Label": "x", "Program": "/opt/tool", "ProgramArguments": ["tool", "-v"], "Disabled": true,
        ] as [String: Any], format: .binary, options: 0)
        let plist = try #require(LaunchPlist.parse(data))
        #expect(plist.program == "/opt/tool" && plist.disabledKey)
    }

    @Test func brokenPlistIsRejected() {
        #expect(LaunchPlist.parse(Data("<?xml version".utf8)) == nil)
        #expect(LaunchPlist.parse(Data("\"just a string\"".utf8)) == nil)
    }

    @Test func targetResolution() {
        #expect(LaunchItemRules.target(program: "/bin/sh", arguments: ["/bin/sh", "/Users/me/bin/backup.sh"], bundleProgram: nil)
            == .script(interpreter: "/bin/sh", script: "/Users/me/bin/backup.sh"))
        #expect(LaunchItemRules.target(program: "/usr/bin/env", arguments: ["env", "python3", "-u", "/Users/me/run.py"], bundleProgram: nil)
            == .script(interpreter: "/usr/bin/env", script: "/Users/me/run.py"))
        #expect(LaunchItemRules.target(program: "/opt/homebrew/bin/python3.12", arguments: ["python3.12", "/srv/a.py"], bundleProgram: nil)
            == .script(interpreter: "/opt/homebrew/bin/python3.12", script: "/srv/a.py"))
        #expect(LaunchItemRules.target(program: "/bin/zsh", arguments: ["/bin/zsh", "-c", "echo hi"], bundleProgram: nil)
            == .inline(interpreter: "/bin/zsh"))
        #expect(LaunchItemRules.target(program: nil, arguments: [], bundleProgram: "Contents/MacOS/helper")
            == .insideApp("Contents/MacOS/helper"))
        #expect(LaunchItemRules.target(program: "node", arguments: ["node", "x.js"], bundleProgram: nil) == .inline(interpreter: "node"))
        #expect(LaunchItemRules.target(program: nil, arguments: [], bundleProgram: nil) == LaunchTarget.none)
    }

    // MARK: Apple / System exclusion

    @Test(arguments: ["/System/Library/CoreServices/x", "/usr/libexec/x", "/usr/bin/caffeinate", "/bin/sh", "/sbin/x",
                      "/Library/Apple/System/x"])
    func systemLocationsAreApple(path: String) {
        #expect(LaunchItemRules.isSystemPath(path))
        #expect(LaunchItemRules.isAppleItem(target: .binary(path), signing: .unsigned))
    }

    @Test(arguments: ["/usr/local/bin/tool", "/Applications/A.app/Contents/MacOS/a", "/opt/homebrew/bin/x", "/Library/PrivilegedHelperTools/x"])
    func thirdPartyLocationsAreNotApple(path: String) {
        #expect(!LaunchItemRules.isSystemPath(path))
        #expect(!LaunchItemRules.isAppleItem(target: .binary(path), signing: .unsigned))
    }

    @Test func appleSignatureAnywhereIsApple() {
        #expect(LaunchItemRules.isAppleItem(target: .binary("/Applications/X.app/Contents/MacOS/x"), signing: .apple))
        // A user script run by Apple's shell is the user's item, judged by the script.
        #expect(!LaunchItemRules.isAppleItem(target: .script(interpreter: "/bin/sh", script: "/Users/me/x.sh"), signing: .unsigned))
        #expect(LaunchItemRules.usesAppleStyleName("com.apple.fake-updater"))
    }

    // MARK: launchctl output

    @Test func parsesPrintDisabled() {
        let text = """
            disabled services = {
            \t\t"com.vendor.a" => disabled
            \t\t"com.vendor.b" => enabled
            \t\t"com.old.c" => true
            \t}
            """
        #expect(LaunchctlOutput.disabled(text) == ["com.vendor.a": true, "com.vendor.b": false, "com.old.c": true])
    }

    @Test func parsesServicesBlock() {
        let text = """
            gui/501 = {
            \tservices = {
            \t\t   80866      - \tcom.vendor.running
            \t\t       0      0 \tcom.vendor.loaded
            \t\t       0   (pe) \tcom.vendor.pe
            \t}
            \tendpoints = {
            \t\t   1 - not.a.service
            \t}
            }
            """
        #expect(LaunchctlOutput.services(text) == ["com.vendor.running": 80866, "com.vendor.loaded": 0, "com.vendor.pe": 0])
    }

    // MARK: Scanner on a fixture

    static func launchctlStub(uid: uid_t = getuid()) -> RecordingCommandRunner {
        RecordingCommandRunner { _, args in
            switch args {
            case ["print-disabled", "gui/\(uid)"]:
                CommandResult(status: 0, stdout: "\t\"com.vendor.unsigned\" => disabled\n", stderr: "")
            case ["print", "gui/\(uid)"]:
                CommandResult(status: 0, stdout: "\tservices = {\n\t\t  4242   - \tcom.vendor.script\n\t}\n", stderr: "")
            case ["print", "system"]:
                CommandResult(status: 0, stdout: "\tservices = {\n\t\t     0   - \tcom.vendor.daemon\n\t}\n", stderr: "")
            default:
                CommandResult(status: 0, stdout: "", stderr: "")
            }
        }
    }

    @Test func scanListsThirdPartyItemsAndHidesApple() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/Applications/Vendor.app/Contents/MacOS/agent", contents: Data("#!/bin/sh\n".utf8))
        try fx.file("~/bin/backup.sh", contents: Data("#!/bin/sh\n".utf8))
        try FileManager.default.createDirectory(at: fx.resolve("/Library/Tools"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/bin/ls", toPath: fx.resolve("/Library/Tools/ls-copy").path)
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.unsigned.plist",
                         ["Label": "com.vendor.unsigned", "Program": "/Applications/Vendor.app/Contents/MacOS/agent"])
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.script.plist",
                         ["Label": "com.vendor.script", "ProgramArguments": ["/bin/sh", fx.roots.home.path.replacingOccurrences(of: fx.root.path, with: "") + "/bin/backup.sh"]])
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.gone.plist",
                         ["Label": "com.vendor.gone", "Program": "/Applications/Gone.app/Contents/MacOS/gone"])
        _ = try fx.plist("~/Library/LaunchAgents/com.apple.lookalike.plist",
                         ["Label": "com.apple.lookalike", "Program": "/Applications/Vendor.app/Contents/MacOS/agent"])
        _ = try fx.plist("~/Library/LaunchAgents/com.apple.system-thing.plist",
                         ["Label": "com.apple.system-thing", "Program": "/usr/libexec/system-thing"])
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.apple-signed.plist",
                         ["Label": "com.vendor.apple-signed", "Program": "/Library/Tools/ls-copy"])
        try fx.file("~/Library/LaunchAgents/com.vendor.broken.plist", contents: Data("<?xml".utf8))
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.emptied.plist", [String: Any]())
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.bundled.plist",
                         ["Label": "com.vendor.bundled", "BundleProgram": "Contents/MacOS/helper"])
        try fx.file("~/Library/LaunchAgents/com.vendor.old.plist.disabled", contents: Data())
        try fx.dir("~/Library/LaunchAgents/folder.plist")
        _ = try fx.plist("/Library/LaunchAgents/com.vendor.global.plist",
                         ["Label": "com.vendor.global", "Program": "/Applications/Vendor.app/Contents/MacOS/agent"])
        _ = try fx.plist("/Library/LaunchDaemons/com.vendor.daemon.plist",
                         ["Label": "com.vendor.daemon", "Program": "/Library/PrivilegedHelperTools/com.vendor.daemon"])

        let runner = Self.launchctlStub()
        let report = await LaunchItemScanner(roots: fx.roots, runner: runner).scan(apps: AppIndex(apps: []))
        let byLabel = Dictionary(uniqueKeysWithValues: report.items.map { ($0.label, $0) })

        #expect(Set(byLabel.keys) == ["com.vendor.unsigned", "com.vendor.script", "com.vendor.gone", "com.apple.lookalike",
                                      "com.vendor.broken", "com.vendor.global", "com.vendor.daemon", "com.vendor.emptied",
                                      "com.vendor.bundled"])
        // Nothing runs (empty job) or the app bundle owns the program: not judged as unsigned code.
        #expect(byLabel["com.vendor.emptied"]?.target == LaunchTarget.none && byLabel["com.vendor.emptied"]?.isFlagged == false)
        #expect(byLabel["com.vendor.bundled"]?.target == .insideApp("Contents/MacOS/helper"))
        #expect(byLabel["com.vendor.bundled"]?.isFlagged == false)
        #expect(report.hiddenAppleCount == 2) // /usr/libexec program and the Apple-signed copy

        let unsigned = try #require(byLabel["com.vendor.unsigned"])
        #expect(unsigned.signing == .unsigned && unsigned.isFlagged && unsigned.targetExists)
        #expect(unsigned.kind == .userAgent && unsigned.canRemove && unsigned.isDisabled && !unsigned.isLoaded)
        #expect(unsigned.ownerName == "Vendor")

        let script = try #require(byLabel["com.vendor.script"])
        guard case .script(let interpreter, _) = script.target else { Issue.record("expected script"); return }
        #expect(interpreter == "/bin/sh" && script.targetExists && script.signing == .unsigned)
        #expect(script.isLoaded && script.pid == 4242)

        let gone = try #require(byLabel["com.vendor.gone"])
        #expect(!gone.targetExists && gone.signing == .missing && !gone.isFlagged)

        #expect(byLabel["com.apple.lookalike"]?.isFlagged == true)
        #expect(byLabel["com.vendor.broken"]?.problem != nil && byLabel["com.vendor.broken"]?.canRemove == true)

        let global = try #require(byLabel["com.vendor.global"])
        #expect(global.kind == .globalAgent && !global.canRemove)
        let daemon = try #require(byLabel["com.vendor.daemon"])
        #expect(daemon.kind == .daemon && !daemon.canRemove && daemon.isLoaded && daemon.pid == nil)

        // Scans run read-only commands only.
        #expect(!runner.calls.isEmpty)
        #expect(runner.calls.allSatisfy { ReadOnlyCommands.isReadOnly($0[0], Array($0.dropFirst())) })
    }

    @Test func emptyAndMissingFoldersGiveNoItems() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("~/Library/LaunchAgents")
        let report = await LaunchItemScanner(roots: fx.roots, runner: RecordingCommandRunner()).scan(apps: AppIndex(apps: []))
        #expect(report.items.isEmpty && report.deniedFolders.isEmpty && report.hiddenAppleCount == 0)
    }

    @Test func permissionDeniedFolderIsReported() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.a.plist", ["Label": "com.vendor.a", "Program": "/opt/a"])
        fx.lock(fx.resolve("~/Library/LaunchAgents"))
        let report = await LaunchItemScanner(roots: fx.roots, runner: RecordingCommandRunner()).scan(apps: AppIndex(apps: []))
        #expect(report.deniedFolders == [.userAgent])
        #expect(report.items.isEmpty)
    }

    @Test func symlinkedPlistOutsideTheFolderCantBeRemoved() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        let outside = try fx.plist("/opt/brew/homebrew.mxcl.db.plist", ["Label": "homebrew.mxcl.db", "Program": "/opt/brew/bin/db"])
        try fx.symlink("~/Library/LaunchAgents/homebrew.mxcl.db.plist", to: outside.path)
        let report = await LaunchItemScanner(roots: fx.roots, runner: RecordingCommandRunner()).scan(apps: AppIndex(apps: []))
        let item = try #require(report.items.first)
        #expect(item.label == "homebrew.mxcl.db")
        #expect(!item.canRemove) // the guard refuses a link whose target leaves ~/Library/LaunchAgents
    }

    @Test func launchctlFailureIsANoteNotAnError() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        _ = try fx.plist("~/Library/LaunchAgents/com.vendor.a.plist", ["Label": "com.vendor.a", "Program": "/opt/a"])
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "nope") }
        let report = await LaunchItemScanner(roots: fx.roots, runner: runner).scan(apps: AppIndex(apps: []))
        #expect(report.items.count == 1 && report.statusNote != nil)
    }
}
