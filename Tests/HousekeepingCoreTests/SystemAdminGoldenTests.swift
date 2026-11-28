import Foundation
import Testing
@testable import HousekeepingCore

/// Golden strings for the admin commands, recorded against the code from before the M7 consolidation
/// (M5 `AdministratorScript.wrap`, M4 `PackageReceipts.forgetCommand`). They pass on both versions:
/// the shared builder must not change a single byte of what the old call sites produced.
@Suite("System · admin script golden")
struct SystemAdminGoldenTests {
    static let osascript = "/usr/bin/osascript"

    func wrapped(_ commands: [SystemCommand]) -> [String] {
        let command = AdministratorScript.wrap(commands)
        return [command.executable] + command.arguments
    }

    @Test func maintenanceAndLaunchdCommandsAreUnchanged() {
        #expect(wrapped([SystemCommand("/usr/bin/dscacheutil", ["-flushcache"]),
                         SystemCommand("/usr/bin/killall", ["-HUP", "mDNSResponder"])])
            == [Self.osascript, "-e",
                #"do shell script "/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder" with administrator privileges"#])
        #expect(wrapped([SystemCommand("/usr/bin/mdutil", ["-E", "/"])])
            == [Self.osascript, "-e", #"do shell script "/usr/bin/mdutil -E /" with administrator privileges"#])
        #expect(wrapped([SystemCommand("/usr/sbin/diskutil", ["resetUserPermissions", "/", "501"])])
            == [Self.osascript, "-e", #"do shell script "/usr/sbin/diskutil resetUserPermissions / 501" with administrator privileges"#])
        #expect(wrapped([SystemCommand("/bin/launchctl", ["bootout", "system/com.vendor.helper"]),
                         SystemCommand("/bin/launchctl", ["disable", "system/com.vendor.helper"])])
            == [Self.osascript, "-e",
                #"do shell script "/bin/launchctl bootout system/com.vendor.helper; /bin/launchctl disable system/com.vendor.helper" with administrator privileges"#])
    }

    @Test func awkwardWordsAreQuotedAsBefore() {
        func network(_ ssid: String) -> [String] {
            wrapped([SystemCommand("/usr/sbin/networksetup", ["-removepreferredwirelessnetwork", "en0", ssid])])
        }
        let prefix = #"do shell script "/usr/sbin/networksetup -removepreferredwirelessnetwork en0 "#
        let suffix = #"" with administrator privileges"#
        // word → how it appears inside the AppleScript literal
        let cases: [(String, String)] = [
            ("Cafe", "Cafe"),
            ("Airport Free", "'Airport Free'"),
            (#"Café "Guest" it's"#, #"'Café \"Guest\" it'\\''s'"#),
            ("a;b", "'a;b'"),
            ("$(id)", "'$(id)'"),
            ("`id`", "'`id`'"),
            (#"back\slash"#, #"'back\\slash'"#),
            ("line\nbreak", "'line\nbreak'"),
            ("", "''"),
            ("user@host:5%+,=", "user@host:5%+,="),
        ]
        for (ssid, literal) in cases {
            #expect(network(ssid) == [Self.osascript, "-e", prefix + literal + suffix], "\(ssid.debugDescription)")
        }
    }

    @Test func stepInvocationsAreUnchanged() {
        let command = SystemCommand("/bin/launchctl", ["enable", "system/com.vendor.helper"])
        #expect(SystemStep.user(command).invocation == command)
        #expect(SystemStep.admin([command]).invocation
            == SystemCommand(Self.osascript, ["-e", #"do shell script "/bin/launchctl enable system/com.vendor.helper" with administrator privileges"#]))
        #expect(SystemStep.admin([command]).commands == [command])
        #expect(command.shellLine == "/bin/launchctl enable system/com.vendor.helper")
        #expect(SystemCommand("/usr/bin/x", ["it's", "a b"]).shellLine == #"/usr/bin/x 'it'\''s' 'a b'"#)
    }

    @Test func forgetCommandIsUnchanged() throws {
        let one = try #require(PackageReceipts.forgetCommand(["com.example.notes.pkg"]))
        #expect(one.executable == Self.osascript)
        #expect(one.arguments == ["-e", #"do shell script "/usr/sbin/pkgutil --forget com.example.notes.pkg" with administrator privileges"#])

        let two = try #require(PackageReceipts.forgetCommand(["com.Vendor-App_2.pkg", "9lives.helper"]))
        #expect(two.executable == Self.osascript)
        #expect(two.arguments == ["-e",
            #"do shell script "/usr/sbin/pkgutil --forget com.Vendor-App_2.pkg && /usr/sbin/pkgutil --forget 9lives.helper" with administrator privileges"#])
    }

    @Test func forgetAllowlistStillRefuses() {
        let refused: [[String]] = [
            [], [""], ["-rf"], ["com.x; rm -rf ~"], [#"com.x"y"#], ["com.x y"], ["com.x$(id)"], ["com.x`id`"],
            ["com.x\nid"], [#"com.x\"#], ["com.x'"], ["ünï.code"], [String(repeating: "a", count: 201)],
            ["com.good.pkg", "com.bad;pkg"],
        ]
        for ids in refused {
            #expect(PackageReceipts.forgetCommand(ids) == nil, "\(ids)")
        }
        #expect(PackageReceipts.forgetCommand([String(repeating: "a", count: 200)]) != nil)
    }
}
