import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only check on the real Mac: the consolidated signing reader against the pre-M7 readers, over every app and
/// every launch-item program, plus timing. Opt-in: `HK_REAL_SCAN=1 swift test --filter SystemRealMac`.
/// Prints counts only, never names.
@Suite("SystemRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct SystemRealMacTests {
    static let roots = Roots.system

    static func apps() -> [URL] {
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities"].map { roots.path($0) } + [roots.home("Applications")]
        return folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "app" }
        }
    }

    /// `Program` or `ProgramArguments[0]` of every launchd plist the Performance module lists.
    static func launchPrograms() -> [URL] {
        let folders = [roots.home("Library/LaunchAgents"), roots.path("/Library/LaunchAgents"),
                       roots.path("/Library/LaunchDaemons")]
        return folders.flatMap { folder -> [URL] in
            let plists = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return plists.compactMap { url in
                guard let data = try? Data(contentsOf: url),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                else { return nil }
                let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
                return program.map { URL(fileURLWithPath: $0) }
            }
        }
    }

    @Test func signingMatchesTheLegacyReaders() {
        let apps = Self.apps()
        let executables = apps.compactMap { Bundle(url: $0)?.executableURL }
        let programs = Self.launchPrograms()
        let clock = ContinuousClock()

        var appInfo: [SigningInfo] = []
        let appsNew = clock.measure { appInfo = apps.map(CodeSigning.read) }
        let appsOld = clock.measure { _ = apps.map(LegacyCodeSigning.read) }
        let checked = programs + executables
        var verdicts: [SigningVerdict] = []
        let checksNew = clock.measure { verdicts = checked.map(SigningCheck.check) }
        let checksOld = clock.measure { _ = checked.map(LegacySigningCheck.check) }

        let m4Mismatches = zip(apps, appInfo).filter { LegacyCodeSigning.read($0) != $1 }.count
        let m5Mismatches = zip(checked, verdicts).filter { LegacySigningCheck.check($0) != $1 }.count
        let m5Bundles = apps.filter { SigningCheck.check($0) != LegacySigningCheck.check($0) }.count

        let statuses = Dictionary(grouping: appInfo, by: \.status.rawValue).mapValues(\.count)
        let kinds = Dictionary(grouping: verdicts, by: { "\($0)".prefix(while: { $0 != "(" }) }).mapValues(\.count)
        print("SIGNING apps \(apps.count): new \(appsNew), legacy \(appsOld), mismatches \(m4Mismatches) — \(statuses)")
        print("SIGNING programs \(programs.count) + executables \(executables.count): new \(checksNew), "
              + "legacy \(checksOld), mismatches \(m5Mismatches), bundle mismatches \(m5Bundles) — \(kinds)")
        #expect(m4Mismatches == 0 && m5Mismatches == 0 && m5Bundles == 0)
    }
}
