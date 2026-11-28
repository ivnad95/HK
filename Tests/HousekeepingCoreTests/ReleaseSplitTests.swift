import Foundation
import Testing
@testable import HousekeepingCore

/// M15R: release builds contain no development or simulation code. The release gate (scripts/check-release.sh) runs
/// against fake bundles in temp fixtures; the source and script checks are read-only looks at the repo.
@Suite("Release split")
struct ReleaseSplitTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    static func text(_ relative: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(relative), encoding: .utf8)
    }

    struct Run {
        let status: Int32
        let output: String
    }

    /// Runs a repo script with a clean environment (no HK_* variables).
    static func run(_ script: String, _ arguments: [String], env: [String: String] = [:], home: URL) throws -> Run {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [repo.appendingPathComponent("scripts/\(script)").path] + arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": home.path].merging(env) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    /// A tiny Mach-O whose only string of note is a 48-byte placeholder, compiled once (no debug info, so no paths).
    static let template: Data? = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hk-gate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("m.c")
        let binary = folder.appendingPathComponent("m")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try """
            #include <stdio.h>
            static const char marker[] = "\(placeholder)";
            int main(int argc, char **argv) { puts(argc > 5 ? marker : "ok"); return 0; }
            """.write(to: source, atomically: true, encoding: .utf8)
            let clang = Process()
            clang.executableURL = URL(fileURLWithPath: "/usr/bin/clang")
            clang.arguments = ["-O1", "-o", binary.path, source.path]
            try clang.run()
            clang.waitUntilExit()
            guard clang.terminationStatus == 0 else { return nil }
            return try Data(contentsOf: binary)
        } catch {
            return nil
        }
    }()
    static let placeholder = String(repeating: "PLACEHOLDER-", count: 4)

    /// The template with `marker` written over the placeholder (NUL-padded): it shows up in `strings -a`.
    static func machO(containing marker: String?) throws -> Data {
        var data = try #require(template, "clang couldn't build the test binary")
        guard let marker else { return data }
        let range = try #require(data.range(of: Data(placeholder.utf8)))
        let bytes = Array(marker.utf8)
        #expect(bytes.count < range.count)
        data.replaceSubrange(range, with: bytes + Array(repeating: 0, count: range.count - bytes.count))
        return data
    }

    /// A fake bundle: Info.plist with `bundleID`, the main executable (`marker` inside) and a clean helper.
    static func bundle(_ fixture: Fixture, bundleID: String = "app.housekeeping.mac", marker: String? = nil) throws -> URL {
        let contents = "/dist/Housekeeper.app/Contents"
        try fixture.file("\(contents)/MacOS/Housekeeper", contents: try machO(containing: marker))
        try fixture.file("\(contents)/MacOS/HousekeepingHelper", contents: try machO(containing: nil))
        try fixture.file("\(contents)/Resources/notes.txt", contents: Data("HK_ROOT autopilot Inkwell (not code)".utf8))
        _ = try fixture.plist("\(contents)/Info.plist", ["CFBundleIdentifier": bundleID, "CFBundleExecutable": "Housekeeper"])
        return fixture.resolve("/dist/Housekeeper.app")
    }

    // MARK: The release gate

    @Test func aCleanReleaseBundlePasses() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try Self.run("check-release.sh", [try Self.bundle(fixture).path], home: fixture.home)
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("Mach-O files: 2"))   // only Mach-O files count; notes.txt is ignored
        #expect(result.output.contains("Release gate passed"))
    }

    @Test(arguments: ["HK_ROOT", "HK_AUTOPILOT=results", "Autopilot", "SidebarAutopilot", "menu-bar stand-in",
                      "CompanionStandIn", "Inkwell", "Marble Browser", "com.marble.browser", "Tunebox", "Pixelforge",
                      "Archive SSD", "Field Recorder", "/tmp/hk-fixture", ".hk-commands", "Development root: /tmp",
                      "HK-PRO-TEST-001"])
    func developmentStringsFailTheGate(_ marker: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try Self.run("check-release.sh", [try Self.bundle(fixture, marker: marker).path], home: fixture.home)
        #expect(result.status == 1, "\(result.output)")
        #expect(result.output.contains("Release gate FAILED"))
        #expect(result.output.contains(marker), "the report names what it found")
    }

    @Test func theDevelopmentFlavourFailsTheGate() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let app = try Self.bundle(fixture, bundleID: "app.housekeeping.mac.dev")
        let result = try Self.run("check-release.sh", [app.path], home: fixture.home)
        #expect(result.status == 1)
        #expect(result.output.contains("the dev flavour never ships"))
    }

    @Test func signingRefusesADevelopmentBuildAndSignsNothing() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let app = try Self.bundle(fixture, marker: "HK_AUTOPILOT")
        let result = try Self.run("sign-release.sh", ["--dry-run", "--app", app.path],
                                  env: ["HK_SIGN_IDENTITY": "Developer ID Application: Test Person (ABCDE12345)"],
                                  home: fixture.home)
        #expect(result.status == 1)
        #expect(result.output.contains("isn't a clean release build. Nothing was signed."))
        #expect(!result.output.contains("would run: codesign"))
    }

    // MARK: Sources

    /// Development-only files are wrapped whole, so a release build compiles none of their code.
    @Test func developmentOnlyFilesAreWrappedWhole() throws {
        let app = Self.repo.appendingPathComponent("Sources/Housekeeping")
        let names = try #require(FileManager.default.subpaths(atPath: app.path))
        let autopilots = names.filter { $0.hasSuffix("Autopilot.swift") }
        #expect(autopilots.count >= 10)
        let others = ["MenuBar/CompanionStandIn.swift", "SpaceLens/SphereOrbitBench.swift", "Updates/ScreenshotReveal.swift",
                      "Applications/UninstallPreview.swift"]
        for name in autopilots + others {
            let lines = try Self.text("Sources/Housekeeping/\(name)").split(separator: "\n")
            #expect(lines.first?.hasPrefix("#if HOUSEKEEPER_DEV") == true, "\(name)")
            #expect(lines.last == "#endif", "\(name)")
        }
    }

    @Test func debugBuildsAloneDefineTheFlag() throws {
        let package = try Self.text("Package.swift")
        #expect(package.contains(#"[.define("HOUSEKEEPER_DEV", .when(configuration: .debug))]"#))
        #expect(package.contains(#".target(name: "HousekeepingCore", swiftSettings: development)"#))
        #expect(package.contains(#"dependencies: ["HousekeepingCore"], swiftSettings: development)"#))
        // These tests build in debug, so Core has the development seams (fixture roots from HK_ROOT).
        #expect(Roots.fromEnvironment(["HK_ROOT": "/tmp/fx"]).isOverridden)
    }

    @Test func releaseRootsNeverReadTheEnvironment() throws {
        let roots = try Self.text("Sources/HousekeepingCore/Roots.swift")
        // The `#else` branch of the `#if HOUSEKEEPER_DEV` that holds the development `fromEnvironment(_:)`.
        let development = try #require(roots.range(of: "public static func fromEnvironment(_ env:"))
        let release = try #require(roots.range(of: "#else\n", range: development.upperBound..<roots.endIndex))
        let end = try #require(roots.range(of: "#endif", range: release.upperBound..<roots.endIndex))
        let code = roots[release.upperBound..<end.lowerBound].split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        #expect(code.map { $0.trimmingCharacters(in: .whitespaces) } == ["public static func fromEnvironment() -> Roots { .system }"])
        #expect(!code.contains { $0.contains("HK_ROOT") || $0.contains("environment") })
    }

    // MARK: Scripts

    @Test func eachScriptUsesItsFlavour() throws {
        let shared = try Self.text("scripts/lib/bundle-app.zsh")
        #expect(shared.contains("SWIFT_BUILD=(swift build -c release --arch arm64 --arch x86_64)\n"))
        #expect(shared.contains("SWIFT_BUILD=(swift build -c release --scratch-path .build/dev -Xswiftc -DHOUSEKEEPER_DEV)"))
        #expect(shared.contains(#"APP="build/dev/Housekeeper Dev.app""#))
        #expect(shared.contains(#"bundle_id=app.housekeeping.mac.dev name="Housekeeper Dev""#))

        let release = try Self.text("scripts/bundle.sh")
        let build = try #require(release.range(of: "bundle_app release"))
        let gate = try #require(release.range(of: "./scripts/check-release.sh \"$APP\""))
        #expect(build.upperBound < gate.lowerBound)
        #expect(!release.contains("HOUSEKEEPER_DEV\n") && !release.contains("-DHOUSEKEEPER_DEV"))
        #expect(try Self.text("scripts/bundle-dev.sh").contains("bundle_app dev"))

        for script in ["shoot.sh", "finder-launch.sh"] {
            let text = try Self.text("scripts/\(script)")
            #expect(text.contains("source scripts/lib/dev-app.zsh") && text.contains("dev_app_unregister"), "\(script)")
            #expect(!text.contains("build/Housekeeper.app"), "\(script) must run the dev app")
        }
        for script in ["dmg.sh", "sign-release.sh"] {
            let text = try Self.text("scripts/\(script)")
            #expect(text.contains("./scripts/check-release.sh \"$APP\""), "\(script)")
            #expect(!text.contains("build/dev") && !text.contains("bundle-dev"), "\(script) is release only")
        }
    }

    /// LaunchServices clean-up touches this checkout's build outputs only (the dev bundle and build/Housekeeper.app),
    /// never /Applications. Each helper checks its own path before calling `lsregister -u`.
    @Test func onlyBuildOutputsAreUnregistered() throws {
        let guards = [
            "lib/dev-app.zsh": #"[[ $app == $PWD/build/dev/*.app && $app != *..* ]]"#,
            "lib/release-app.zsh": #"[[ $app == $PWD/build/Housekeeper.app && $app != *..* ]]"#,
        ]
        let scripts = Self.repo.appendingPathComponent("scripts")
        let names = try #require(FileManager.default.subpaths(atPath: scripts.path))
        for name in names where name.hasSuffix(".sh") || name.hasSuffix(".zsh") {
            let text = try Self.text("scripts/\(name)")
            guard text.contains("lsregister") else { continue }
            #expect(guards[name] != nil, "\(name) mentions lsregister")
        }
        for (name, pathCheck) in guards {
            let text = try Self.text("scripts/\(name)")
            #expect(text.contains(pathCheck), "\(name) doesn't check the path it unregisters")
            let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
            let calls = code.filter { $0.contains(#""$LSREGISTER""#) } // the only way either file runs lsregister
            #expect(calls.count == 1 && calls[0].contains(#""$LSREGISTER" -u "$app""#), "\(name): \(calls)")
            #expect(!code.contains { $0.contains("/Applications") }, "\(name) names /Applications")
        }
    }
}
