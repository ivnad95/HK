import Foundation
import Testing
@testable import HousekeepingCore

/// M24b: simulator devices whose runtime is gone, test-run clones, Playgrounds devices and per-runtime dyld caches,
/// with `simctl` answered from the fixture (`.hk-commands`), never the real Mac.
@Suite("CleanupSimulators")
struct CleanupSimulatorTests {
    static let developer = "/Applications/Xcode.app/Contents/Developer"
    static let devices = """
    { "devices" : {
      "com.apple.CoreSimulator.SimRuntime.iOS-17-0" : [
        { "udid" : "AAAA-1", "name" : "iPhone 15 (old)", "state" : "Shutdown", "isAvailable" : false,
          "availabilityError" : "runtime profile not found using \\"System\\" match policy",
          "dataPath" : "/Users/me/Library/Developer/CoreSimulator/Devices/AAAA-1/data",
          "deviceTypeIdentifier" : "com.apple.CoreSimulator.SimDeviceType.iPhone-15" },
        { "udid" : "CCCC-3", "name" : "iPad (running)", "state" : "Booted", "isAvailable" : false,
          "availabilityError" : "runtime profile not found" }
      ],
      "com.apple.CoreSimulator.SimRuntime.iOS-18-0" : [
        { "udid" : "BBBB-2", "name" : "iPhone 16", "state" : "Shutdown", "isAvailable" : true,
          "dataPath" : "/Users/me/Library/Developer/CoreSimulator/Devices/BBBB-2/data" }
      ] } }
    """
    static let runtimes = """
    { "runtimes" : [
      { "identifier" : "com.apple.CoreSimulator.SimRuntime.iOS-18-0", "buildversion" : "22A3362",
        "isAvailable" : true, "name" : "iOS 18.0", "version" : "18.0",
        "runtimeRoot" : "/Library/Developer/CoreSimulator/Volumes/iOS_22A3362/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 18.0.simruntime/Contents/Resources/RuntimeRoot" }
    ] }
    """

    /// The selected Xcode's simctl, found through /var/db/xcode_select_link, and the fixture's canned answers.
    static func installXcode(_ fx: Fixture) throws {
        try fx.file("\(developer)/usr/bin/simctl")
        try fx.dir("/var/db")
        try fx.symlink("/var/db/xcode_select_link", to: fx.resolve(developer).path)
        try fx.file("/.hk-commands/simctl list -j devices.txt", contents: Data(devices.utf8))
        try fx.file("/.hk-commands/simctl list -j runtimes.txt", contents: Data(runtimes.utf8))
    }

    static func simulatorTree(_ fx: Fixture) throws {
        let core = "~/Library/Developer/CoreSimulator"
        for udid in ["AAAA-1", "BBBB-2", "CCCC-3"] { try fx.file("\(core)/Devices/\(udid)/data/Library/db", bytes: 9_000) }
        try fx.file("\(core)/Devices/device_set.plist", bytes: 500)
        try fx.file("\(core)/Caches/dyld/24A335/com.apple.CoreSimulator.SimRuntime.iOS-18-0.22A3362/closure", bytes: 6_000)
        try fx.file("\(core)/Caches/dyld/24A335/com.apple.CoreSimulator.SimRuntime.iOS-17-0.21A328/closure", bytes: 6_000)
        try fx.file("\(core)/Caches/Personalization/x", bytes: 6_000)
        _ = try fx.plist("~/Library/Developer/XCTestDevices/DDDD-4/device.plist", ["name": "Clone 1 of iPhone 16"])
        try fx.file("~/Library/Developer/XCTestDevices/DDDD-4/data/x", bytes: 5_000)
        try CleanupProjectTests.ageTree(fx, "~/Library/Developer/XCTestDevices/DDDD-4", days: 2)
        try fx.file("~/Library/Developer/XCTestDevices/EEEE-5/data/x", bytes: 5_000) // a test run may be using it
        try fx.file("~/Library/Developer/XCPGDevices/FFFF-6/data/x", bytes: 5_000)
        try CleanupProjectTests.ageTree(fx, "~/Library/Developer/XCPGDevices/FFFF-6", days: 40)
        try fx.file("~/Library/Developer/XCPGDevices/GGGG-7/data/x", bytes: 5_000)
    }

    static func items(_ fx: Fixture) async throws -> [String: ScanItem] {
        let category = try CleanupDeveloperTests.category(await CleanupDeveloperTests.scan(fx), CleanupCatalog.simulatorCaches)
        return Dictionary(uniqueKeysWithValues: category.items.map { ($0.title ?? $0.url.lastPathComponent, $0) })
    }

    @Test func unavailableShutdownDevicesAreOfferedForReview() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.installXcode(fx)
        try Self.simulatorTree(fx)
        let found = try await Self.items(fx)
        let old = try #require(found["iPhone 15 (old)"])
        #expect(old.url == fx.resolve("~/Library/Developer/CoreSimulator/Devices/AAAA-1"))
        #expect(old.risk == .review && !old.selected && old.canTrash && old.quitOwnerFirst)
        #expect(old.detail == "runtime profile not found using \"System\" match policy" && old.ownerName == "Simulator")
        // Never an available device, never a running one, never the Devices folder or its plist.
        let listed = Set(found.values.map(\.url.lastPathComponent))
        #expect(listed.isDisjoint(with: ["BBBB-2", "CCCC-3", "Devices", "device_set.plist"]))
        // dyld caches per runtime build: safe once no listed runtime has that build.
        #expect(found["Simulator · dyld · iOS-17-0.21A328"]?.risk == .safe)
        #expect(found["Simulator · dyld · iOS-18-0.22A3362"]?.risk == .review)
        #expect(found["Simulator · dyld · iOS-18-0.22A3362"]?.detail == "Its runtime is installed")
        #expect(found["Simulator · Personalization"]?.risk == .safe)
        // Test-run clones after a day, Playgrounds devices like Build Data.
        #expect(found["Test device · Clone 1 of iPhone 16"]?.risk == .safe)
        #expect(found["Test device · EEEE-5"]?.risk == .review)
        #expect(found["Playgrounds device · FFFF-6"]?.risk == .review) // a whole device with playground data (M24b review)
        #expect(found["Playgrounds device · GGGG-7"]?.risk == .review)
        #expect(Set(found.keys) == Self.alwaysListed.union(["iPhone 15 (old)"]))
    }

    static let alwaysListed: Set<String> = [
        "Simulator · dyld · iOS-17-0.21A328", "Simulator · dyld · iOS-18-0.22A3362", "Simulator · Personalization",
        "Test device · Clone 1 of iPhone 16", "Test device · EEEE-5", "Playgrounds device · FFFF-6", "Playgrounds device · GGGG-7",
    ]

    @Test func withoutXcodeTheDevicePartIsSkippedAndNothingRuns() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.simulatorTree(fx)
        let found = try await Self.items(fx)
        #expect(found["iPhone 15 (old)"] == nil)
        #expect(found["Simulator · dyld · iOS-18-0.22A3362"]?.risk == .safe)
        #expect(found["Simulator · dyld · iOS-18-0.22A3362"]?.detail == nil)
        #expect(Set(found.keys) == Self.alwaysListed)
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 0, stdout: Self.devices, stderr: "") }
        #expect(await SimulatorList.read(roots: fx.roots, commands: runner) == SimulatorList())
        #expect(runner.calls.isEmpty)
    }

    @Test func simctlIsTheSelectedXcodesNeverXcrun() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.installXcode(fx)
        let runner = RecordingCommandRunner { _, arguments in
            CommandResult(status: 0, stdout: arguments.last == "devices" ? Self.devices : Self.runtimes, stderr: "")
        }
        let list = await SimulatorList.read(roots: fx.roots, commands: runner)
        let simctl = fx.resolve("/var/db/xcode_select_link/usr/bin/simctl").path
        #expect(Set(runner.calls) == [[simctl, "list", "-j", "devices"], [simctl, "list", "-j", "runtimes"]])
        #expect(list.unavailable.keys.sorted() == ["AAAA-1"])
        #expect(list.runtimeBuilds == ["com.apple.CoreSimulator.SimRuntime.iOS-18-0.22A3362"])
        #expect(ReadOnlyCommands.isReadOnly(simctl, ["list", "-j", "devices"]))
        #expect(!ReadOnlyCommands.isReadOnly(simctl, ["delete", "unavailable"]))
        #expect(!ReadOnlyCommands.isReadOnly("/usr/bin/xcrun", ["simctl", "list"]))
    }

    /// Seen on a real Mac: the link still names a deleted Xcode-beta while xcode-select itself falls back to Xcode.app.
    @Test func aDanglingLinkFallsBackToXcodeApp() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.dir("/var/db")
        try fx.symlink("/var/db/xcode_select_link", to: fx.resolve("/Applications/Xcode-beta.app/Contents/Developer").path)
        try fx.file("\(Self.developer)/usr/bin/simctl")
        let runner = RecordingCommandRunner { _, _ in CommandResult(status: 0, stdout: Self.devices, stderr: "") }
        let list = await SimulatorList.read(roots: fx.roots, commands: runner)
        #expect(runner.calls.map(\.first) == [fx.resolve("\(Self.developer)/usr/bin/simctl").path, fx.resolve("\(Self.developer)/usr/bin/simctl").path])
        #expect(list.unavailable.keys.sorted() == ["AAAA-1"])
    }

    @Test func aFailingSimctlLeavesTheListEmpty() async throws {
        let fx = try Fixture(); defer { fx.remove() }
        try Self.installXcode(fx)
        let failing = RecordingCommandRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "CoreSimulatorService connection interrupted") }
        #expect(await SimulatorList.read(roots: fx.roots, commands: failing) == SimulatorList())
        let garbage = RecordingCommandRunner { _, _ in CommandResult(status: 0, stdout: "not json", stderr: "") }
        #expect(await SimulatorList.read(roots: fx.roots, commands: garbage) == SimulatorList())
    }
}
