import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// Silent Full Disk Access detection, on fixture trees only (chmod 000 stands in for macOS refusing).
@Suite("FullDiskAccess")
struct FullDiskAccessTests {
    static let userTCC = "~/Library/Application Support/com.apple.TCC/TCC.db"
    static let safari = "~/Library/Safari"
    static let systemTCC = "/Library/Application Support/com.apple.TCC/TCC.db"

    @Test func readableUserDatabaseMeansGranted() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file(Self.userTCC, bytes: 4096)
        let report = FullDiskAccess.check(fx.roots)
        #expect(report.status == .granted)
        #expect(report.probes.first?.outcome == .readable)
    }

    @Test func lockedUserDatabaseMeansDenied() throws {
        let fx = try Fixture(); defer { fx.remove() }
        fx.lock(try fx.file(Self.userTCC, bytes: 4096))
        let report = FullDiskAccess.check(fx.roots)
        #expect(report.status == .denied)
        #expect(report.probes.first?.outcome == .denied(EACCES))
    }

    @Test func lockedSafariFolderMeansDenied() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file(Self.safari + "/History.db")
        fx.lock(fx.resolve(Self.safari))
        #expect(FullDiskAccess.check(fx.roots).status == .denied)
    }

    @Test func lockedParentFolderMeansDenied() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file(Self.userTCC)
        fx.lock(fx.resolve("~/Library/Application Support/com.apple.TCC"))
        let report = FullDiskAccess.check(fx.roots)
        #expect(report.status == .denied)
        #expect(report.probes.first?.outcome == .denied(EACCES))
    }

    @Test func lockedGrandparentFolderMeansDenied() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file(Self.userTCC)
        fx.lock(fx.resolve("~/Library/Application Support"))
        #expect(FullDiskAccess.check(fx.roots).probes.first?.outcome == .denied(EACCES))
    }

    @Test func nothingThereMeansUnknown() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let report = FullDiskAccess.check(fx.roots)
        #expect(report.status == .unknown)
        #expect(report.probes.allSatisfy { $0.outcome == .missing })
    }

    @Test func emptySafariFolderIsReadable() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir(Self.safari)
        #expect(FullDiskAccess.check(fx.roots).status == .granted)
    }

    /// The real layout on macOS 27: no per-user database, Safari refused, system database readable.
    @Test func oneReadableProbeWins() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file(Self.safari + "/History.db")
        fx.lock(fx.resolve(Self.safari))
        try fx.file(Self.systemTCC)
        let report = FullDiskAccess.check(fx.roots)
        #expect(report.status == .granted)
        #expect(report.probes.map(\.outcome) == [.missing, .denied(EACCES), .readable])
    }

    @Test func symlinkIsNeverFollowed() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let elsewhere = try Fixture(); defer { elsewhere.remove() }
        let outside = try elsewhere.file("/TCC.db")
        try fx.symlink(Self.userTCC, to: outside.path)
        try fx.symlink(Self.safari, to: elsewhere.root.path)
        let report = FullDiskAccess.check(fx.roots)
        #expect(report.status == .unknown)
        #expect(report.probes.prefix(2).allSatisfy { if case .skipped = $0.outcome { true } else { false } })
    }

    @Test func parentSymlinkOutOfTheRootIsSkipped() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let elsewhere = try Fixture(); defer { elsewhere.remove() }
        try elsewhere.file("/TCC.db")
        // ~/Library/Application Support/com.apple.TCC → a folder outside this fixture root
        try fx.symlink("~/Library/Application Support/com.apple.TCC", to: elsewhere.root.path)
        #expect(FullDiskAccess.check(fx.roots).probes.first?.outcome == .skipped("outside the root"))
    }

    @Test func wrongKindIsSkipped() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir(Self.userTCC)          // a folder where a file is expected
        try fx.file(Self.safari)          // a file where a folder is expected
        let report = FullDiskAccess.check(fx.roots)
        #expect(report.status == .unknown)
        #expect(report.probes.prefix(2).allSatisfy { if case .skipped = $0.outcome { true } else { false } })
    }

    @Test func probesStayInsideTheRootAndAwayFromConsentPrompts() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let guarded = FullDiskAccess.promptProtected(fx.roots).map(\.path)
        for probe in FullDiskAccess.probes(fx.roots) {
            #expect(PathUtils.isStrictlyInside(probe.url.path, fx.root.path))
            for place in guarded { #expect(!PathUtils.isInside(probe.url.path, place, caseInsensitive: true)) }
            #expect(!probe.url.path.lowercased().contains(".photoslibrary"))
        }
        // Same on the real roots (paths only; nothing is read here).
        let real = FullDiskAccess.promptProtected(.system).map(\.path)
        for probe in FullDiskAccess.probes(.system) {
            for place in real { #expect(!PathUtils.isInside(probe.url.path, place, caseInsensitive: true)) }
        }
    }

    @Test func checkIsReadOnly() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let db = try fx.file(Self.userTCC, bytes: 2048)
        try fx.file(Self.safari + "/History.db", bytes: 512)
        fx.lock(try fx.file(Self.systemTCC))
        let before = try snapshot(fx.root)
        _ = FullDiskAccess.check(fx.roots)
        _ = FullDiskAccess.check(fx.roots)
        #expect(try snapshot(fx.root) == before)
        #expect(try Data(contentsOf: db).count == 2048)
    }

    @Test func onboardingStateRoundTrip() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let store = OnboardingStore(roots: fx.roots)
        #expect(store.state == OnboardingState())
        #expect(!FileManager.default.fileExists(atPath: store.url.path)) // loading never writes
        store.update { $0.fullDiskAccessReminderDismissed = true }
        #expect(store.lastError == nil)
        #expect(OnboardingStore(roots: fx.roots).state.fullDiskAccessReminderDismissed)
        #expect(PathUtils.isInside(store.url.path, fx.roots.appData.path))
    }

    @Test func corruptOnboardingFileIsReportedAndKept() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let url = fx.roots.appData.appendingPathComponent("onboarding.json")
        try fx.file(url.path.replacingOccurrences(of: fx.root.path, with: ""), contents: Data("{oops".utf8))
        let store = OnboardingStore(roots: fx.roots)
        #expect(store.state == OnboardingState())
        #expect(store.lastError != nil)
        let kept = try FileManager.default.contentsOfDirectory(atPath: fx.roots.appData.path)
        #expect(kept.contains { $0.hasPrefix("onboarding.corrupt-") })
    }

    @Test func unwritableDataFolderIsReported() throws {
        let fx = try Fixture(); defer { fx.remove() }
        fx.lock(try fx.dir(fx.roots.appData.path.replacingOccurrences(of: fx.root.path, with: "")))
        let store = OnboardingStore(roots: fx.roots)
        store.update { $0.fullDiskAccessReminderDismissed = true }
        #expect(store.lastError != nil)
        #expect(store.state.fullDiskAccessReminderDismissed) // kept for this session
    }

    /// Paths, sizes and modification dates of everything under `root` (locked folders as-is).
    private func snapshot(_ root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { continue }
            result[url.path] = "\(info.st_mode) \(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
        }
        return result
    }
}
