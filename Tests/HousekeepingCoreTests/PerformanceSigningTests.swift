import Foundation
import Security
import Testing
@testable import HousekeepingCore

private final class BundleMarker {}

@Suite("Performance · code signing")
struct PerformanceSigningTests {
    @Test func classificationFromFacts() {
        typealias Facts = SigningCheck.Facts
        #expect(SigningCheck.classify(Facts(createStatus: errSecCSUnsigned)) == .unsigned)
        #expect(SigningCheck.classify(Facts(validityStatus: errSecCSUnsigned)) == .unsigned)
        if case .invalid = SigningCheck.classify(Facts(validityStatus: errSecCSSignatureFailed, errorText: "bad")) {} else {
            Issue.record("expected invalid")
        }
        #expect(SigningCheck.classify(Facts(flags: 0x2, satisfiesAppleAnchor: true)) == .apple)
        #expect(SigningCheck.classify(Facts(flags: 0x20002)) == .adHoc)
        #expect(SigningCheck.classify(Facts(teamID: "ABCDE12345", certificateName: "Developer ID Application: Acme Inc (ABCDE12345)"))
            == .developer(teamID: "ABCDE12345", name: "Acme Inc"))
    }

    @Test func flaggedStatuses() {
        #expect(SigningVerdict.unsigned.isFlagged && SigningVerdict.adHoc.isFlagged && SigningVerdict.invalid("x").isFlagged)
        #expect(!SigningVerdict.developer(teamID: "T", name: nil).isFlagged && !SigningVerdict.missing.isFlagged)
    }

    @Test func realFilesAreClassified() throws {
        let fx = try Fixture(); defer { fx.remove() }
        #expect(SigningCheck.check(URL(fileURLWithPath: "/bin/ls")) == .apple)
        let script = try fx.file("/opt/run.sh", contents: Data("#!/bin/sh\necho hi\n".utf8))
        #expect(SigningCheck.check(script) == .unsigned)
        #expect(SigningCheck.check(fx.resolve("/opt/missing")) == .missing)
        // An Apple binary keeps its signature when copied elsewhere.
        try FileManager.default.copyItem(atPath: "/bin/ls", toPath: fx.resolve("/opt/ls").path)
        #expect(SigningCheck.check(fx.resolve("/opt/ls")) == .apple)
        // Permission denied: reported as "can't check", not as a bad signature.
        fx.lock(fx.resolve("/opt/ls"))
        #expect(SigningCheck.check(fx.resolve("/opt/ls")) == .unreadable)
        #expect(!SigningVerdict.unreadable.isFlagged)
    }

    @Test func linkerSignedTestBinaryIsAdHoc() throws {
        let executable = try #require(Bundle(for: BundleMarker.self).executableURL)
        let status = SigningCheck.check(executable)
        // The arm64 linker signs ad hoc: valid, but with no developer identity.
        #expect(status == .adHoc, "got \(status)")
    }
}
