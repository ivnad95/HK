import Foundation
import Security
import Testing
@testable import HousekeepingCore

private final class BundleMarker {}

/// A fixture tree with one file per signing situation. Real `codesign` runs only on fixture copies.
struct SigningFixtures {
    let fx: Fixture
    /// name → file or bundle
    private(set) var items: [(name: String, url: URL)] = []

    init(_ fx: Fixture) throws {
        self.fx = fx
        let manager = FileManager.default
        func copy(_ source: String, to path: String) throws -> URL {
            let url = fx.resolve(path)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: URL(fileURLWithPath: source), to: url)
            return url
        }
        func bundle(_ path: String) throws -> URL {
            let app = fx.resolve(path)
            _ = try copy("/usr/bin/true", to: path + "/Contents/MacOS/Tool")
            let info: [String: Any] = ["CFBundleIdentifier": "com.example.signing", "CFBundleExecutable": "Tool",
                                       "CFBundlePackageType": "APPL"]
            _ = try fx.plist(path + "/Contents/Info.plist", info)
            return app
        }

        items.append(("apple binary copy", try copy("/usr/bin/true", to: "/bin/apple")))
        let stripped = try copy("/usr/bin/true", to: "/bin/stripped")
        try Self.codesign(["--remove-signature", stripped.path])
        items.append(("stripped binary", stripped))
        let adhoc = try copy("/usr/bin/true", to: "/bin/adhoc")
        try Self.codesign(["--force", "--sign", "-", adhoc.path])
        items.append(("ad-hoc binary", adhoc))
        items.append(("shell script", try fx.file("/bin/run.sh", contents: Data("#!/bin/sh\necho hi\n".utf8))))
        items.append(("missing", fx.resolve("/bin/missing")))
        items.append(("plain folder", try fx.dir("/folder")))
        items.append(("symlink to apple copy", try fx.symlink("/bin/link", to: fx.resolve("/bin/apple").path)))
        let unsigned = try bundle("/Applications/Unsigned.app")
        try Self.codesign(["--remove-signature", unsigned.appendingPathComponent("Contents/MacOS/Tool").path])
        items.append(("unsigned bundle", unsigned))
        items.append(("bundle around an Apple-signed tool", try bundle("/Applications/Wrapper.app")))
        let signedBundle = try bundle("/Applications/AdHoc.app")
        try Self.codesign(["--force", "--sign", "-", signedBundle.path])
        items.append(("ad-hoc bundle", signedBundle))
        let tampered = try bundle("/Applications/Tampered.app")
        try Self.codesign(["--force", "--sign", "-", tampered.path])
        _ = try fx.plist("/Applications/Tampered.app/Contents/Info.plist",
                         ["CFBundleIdentifier": "com.example.changed", "CFBundleExecutable": "Tool"])
        items.append(("tampered bundle", tampered))
        let locked = try copy("/usr/bin/true", to: "/bin/locked")
        fx.lock(locked)
        items.append(("unreadable binary", locked))
        if let executable = Bundle(for: BundleMarker.self).executableURL {
            items.append(("linker-signed test binary", executable))
        }
    }

    /// Only ever pointed at fixture copies.
    static func codesign(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
    }
}

@Suite("System · code signature")
struct SystemCodeSignatureTests {
    /// The public wrappers classify every fixture exactly like the pre-consolidation readers.
    @Test func wrappersMatchTheLegacyReaders() throws {
        let fx = try Fixture(); defer { fx.remove() }
        for (name, url) in try SigningFixtures(fx).items {
            #expect(CodeSigning.read(url) == LegacyCodeSigning.read(url), "M4 · \(name)")
            #expect(SigningCheck.check(url) == LegacySigningCheck.check(url), "M5 · \(name)")
        }
    }

    /// Golden values per fixture (M4 status, M5 verdict), so the oracle itself can't drift.
    @Test func classificationPerFixture() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let expected: [String: (SigningInfo.Status, String)] = [
            "apple binary copy": (.apple, "apple"),
            "stripped binary": (.unsigned, "unsigned"),
            "ad-hoc binary": (.adHoc, "adHoc"),
            "shell script": (.unsigned, "unsigned"),
            "missing": (.unreadable, "missing"),
            "plain folder": (.unreadable, "invalid"),
            "symlink to apple copy": (.apple, "apple"),
            "unsigned bundle": (.unsigned, "unsigned"),
            "bundle around an Apple-signed tool": (.apple, "apple"),
            "ad-hoc bundle": (.adHoc, "adHoc"),
            // M4 reads the signing information only; M5 also checks it's intact (Info.plist changed after signing).
            "tampered bundle": (.adHoc, "invalid"),
            "unreadable binary": (.unreadable, "unreadable"),
            "linker-signed test binary": (.adHoc, "adHoc"),
        ]
        let items = try SigningFixtures(fx).items
        #expect(Set(items.map(\.name)) == Set(expected.keys))
        for (name, url) in items {
            guard let (status, verdict) = expected[name] else { continue }
            #expect(CodeSigning.read(url).status == status, "M4 · \(name)")
            let actual = SigningCheck.check(url)
            #expect("\(actual)".hasPrefix(verdict), "M5 · \(name): \(actual)")
        }
        #expect(CodeSigning.read(fx.resolve("/bin/apple")).vendorName == "Apple")
    }

    @Test func depthDecidesWhatIsRead() throws {
        let fx = try Fixture(); defer { fx.remove() }
        _ = try SigningFixtures(fx)
        let apple = fx.resolve("/bin/apple")
        let information = CodeSignature.facts(for: apple, depth: .information)
        #expect(information.informationStatus == errSecSuccess && information.hasIdentifier)
        #expect(information.certificateName.map(CodeSignature.isAppleSoftwareSigning) == true)
        #expect(!information.satisfiesAppleAnchor, "the anchor is only checked at basic validity")
        #expect(CodeSignature.facts(for: apple, depth: .basicValidity).satisfiesAppleAnchor)

        let adhoc = CodeSignature.facts(for: fx.resolve("/bin/adhoc"), depth: .basicValidity)
        #expect(CodeSignature.isAdHoc(flags: adhoc.flags) && adhoc.teamID == nil && adhoc.certificateName == nil)
        #expect(!adhoc.satisfiesAppleAnchor)

        // Not intact: the validity error is kept and nothing more is read.
        let tampered = CodeSignature.facts(for: fx.resolve("/Applications/Tampered.app"), depth: .basicValidity)
        #expect(tampered.validityStatus == errSecCSInfoPlistFailed && tampered.informationStatus == nil)
        let tamperedInfo = CodeSignature.facts(for: fx.resolve("/Applications/Tampered.app"), depth: .information)
        #expect(tamperedInfo.validityStatus == errSecSuccess && tamperedInfo.informationStatus == errSecSuccess)

        let missing = CodeSignature.facts(for: fx.resolve("/bin/missing"), depth: .basicValidity)
        #expect(missing.createStatus != errSecSuccess && missing.informationStatus == nil)
        let stripped = CodeSignature.facts(for: fx.resolve("/bin/stripped"), depth: .information)
        #expect(stripped.createStatus == errSecSuccess && !stripped.hasIdentifier)
    }

    @Test func readingChangesNothing() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let items = try SigningFixtures(fx).items
        let before = try CleanupScannerTests().snapshot(fx.root)
        for (_, url) in items {
            _ = CodeSignature.facts(for: url, depth: .information)
            _ = CodeSignature.facts(for: url, depth: .basicValidity)
            _ = CodeSigning.read(url)
            _ = SigningCheck.check(url)
        }
        #expect(try CleanupScannerTests().snapshot(fx.root) == before)
    }

    @Test func applicationsClassificationFromFacts() {
        typealias Facts = CodeSignature.Facts
        #expect(CodeSigning.info(from: Facts(createStatus: errSecCSUnsigned)).status == .unsigned)
        #expect(CodeSigning.info(from: Facts(createStatus: errSecCSStaticCodeNotFound)).status == .unreadable)
        #expect(CodeSigning.info(from: Facts(informationStatus: errSecCSUnsigned)).status == .unsigned)
        #expect(CodeSigning.info(from: Facts(informationStatus: errSecCSInternalError)).status == .unreadable)
        #expect(CodeSigning.info(from: Facts()).status == .unreadable, "no signing information read")
        #expect(CodeSigning.info(from: Facts(informationStatus: errSecSuccess)).status == .unsigned, "no identifier")
        let developer = CodeSigning.info(from: Facts(teamID: "AB12CD34EF",
            certificateName: "Developer ID Application: Example Ltd (AB12CD34EF)", informationStatus: errSecSuccess,
            hasIdentifier: true))
        #expect(developer == SigningInfo(status: .developer, teamID: "AB12CD34EF", vendorName: "Example Ltd"))
        // Validity facts don't matter to Applications (it never asks for them).
        let adHoc = Facts(validityStatus: errSecCSSignatureFailed, flags: 0x2, informationStatus: errSecSuccess,
                          hasIdentifier: true)
        #expect(CodeSigning.info(from: adHoc).status == .adHoc)
        #expect(SigningCheck.classify(adHoc) != .adHoc)
    }

    @Test func certificateHelpers() {
        #expect(CodeSignature.isAdHoc(flags: 0x2) && CodeSignature.isAdHoc(flags: 0x20002) && !CodeSignature.isAdHoc(flags: 0x10000))
        for apple in ["Software Signing", "macOS Software Signing", "Apple Software Signing"] {
            #expect(CodeSignature.isAppleSoftwareSigning(apple))
        }
        #expect(!CodeSignature.isAppleSoftwareSigning("Apple Mac OS Application Signing"))
        #expect(CodeSignature.holderName(fromCertificate: "Developer ID Application: Example Ltd (AB12CD34EF)") == "Example Ltd")
        #expect(CodeSignature.holderName(fromCertificate: "Developer ID Application: Fox (UK) Ltd (AB12CD34EF)") == "Fox (UK) Ltd")
        #expect(CodeSignature.holderName(fromCertificate: "Apple Development: Jo Smith (ZZ99ZZ99ZZ)") == "Jo Smith")
        #expect(CodeSignature.holderName(fromCertificate: "Software Signing") == nil)
        #expect(CodeSignature.holderName(fromCertificate: "Developer ID Application: ") == nil)
        #expect(CodeSignature.describe(errSecCSUnsigned, errorText: "custom") == "custom")
        #expect(!CodeSignature.describe(errSecCSUnsigned, errorText: nil).isEmpty)
        // Launch-item labels keep M5's own naming rule.
        #expect(SigningCheck.developerName("Developer ID Application: Acme Inc (ABCDE12345)") == "Acme Inc")
    }
}
