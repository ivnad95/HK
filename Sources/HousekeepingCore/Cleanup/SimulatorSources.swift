import Foundation

/// M24b: what `simctl` says about the simulators, read once per scan (`CleanupScanner.scan`), so the Simulator category
/// can tell a device whose runtime is gone from one that still boots. Idea from machkit's
/// UnavailableSimulatorDevicesRule and LittleClean's simulator scan (both MIT, `docs/research/M24/junk-rules.md` §4.4):
/// find simctl through the xcode-select link, never `xcrun`, which offers to install the Command Line Tools on Macs
/// without Xcode.
struct SimulatorList: Sendable, Equatable {
    struct Device: Sendable, Equatable, Decodable {
        let udid: String
        let name: String
        let state: String
        let isAvailable: Bool?
        let availabilityError: String?
    }

    var devices: [Device] = []
    /// `<runtime identifier>.<build>` of every runtime simctl lists: the folder name of its dyld cache.
    var runtimeBuilds: Set<String> = []

    /// By UDID: devices whose runtime is gone and that are shut down. Never a running one, whatever its runtime.
    var unavailable: [String: Device] {
        Dictionary(devices.filter { $0.isAvailable == false && $0.state == "Shutdown" }.map { ($0.udid, $0) },
                   uniquingKeysWith: { first, _ in first })
    }

    /// The selected Xcode's simctl through the xcode-select link, else in /Applications/Xcode.app, which is
    /// xcode-select's own fallback (the link can dangle: it may point at a beta that was deleted).
    static let simctlPaths = ["/var/db/xcode_select_link/usr/bin/simctl",
                              "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl"]
    /// A hung CoreSimulatorService must not hold the scan.
    static let timeout: Duration = .seconds(5) // M24b review: the whole scan waits for this

    /// Empty when no Xcode is installed, or when simctl fails, answers nonsense or takes longer than `timeout`.
    static func read(roots: Roots, commands: any CommandRunning) async -> SimulatorList {
        let simctl = simctlPaths.map { roots.path($0).path }.first { FileManager.default.fileExists(atPath: $0) }
        guard let simctl else { return SimulatorList() }
        return await withTimeout(timeout) {
            async let devices = json(DeviceList.self, commands, simctl, "devices")
            async let runtimes = json(RuntimeList.self, commands, simctl, "runtimes")
            let builds = await runtimes?.runtimes.map { "\($0.identifier).\($0.buildversion)" } ?? []
            return SimulatorList(devices: await devices?.devices.values.flatMap { $0 } ?? [], runtimeBuilds: Set(builds))
        } ?? SimulatorList()
    }

    private struct DeviceList: Decodable { let devices: [String: [Device]] }
    private struct RuntimeList: Decodable {
        struct Runtime: Decodable {
            let identifier: String
            let buildversion: String
        }
        let runtimes: [Runtime]
    }

    private static func json<T: Decodable>(_ type: T.Type, _ commands: any CommandRunning, _ simctl: String,
                                           _ what: String) async -> T? {
        guard let result = try? await commands.run(simctl, ["list", "-j", what]), result.succeeded else { return nil }
        return try? JSONDecoder().decode(type, from: Data(result.stdout.utf8))
    }
}

/// The Simulator category's device parts, merged in `simulatorCaches`. Folders from XcodeClean and xcode-clean.sh
/// (both MIT, `docs/research/M24/clutter-dev.md` §5.2); CoreSimulator re-scans Devices and tolerates a missing folder.
extension CleanupSources {
    static let coreSimulator = "Library/Developer/CoreSimulator"
    static let testDeviceStale: TimeInterval = 86_400
    static let runtimePrefix = "com.apple.CoreSimulator.SimRuntime."

    /// `Devices/<udid>` of every shut-down device whose runtime is gone: it can't start again, but its data folder holds
    /// app sandboxes, so review. Nothing without simctl's list; never the Devices folder itself.
    static func unavailableSimulators(_ ctx: CleanupContext, info: CategoryInfo) -> CategoryResult {
        let unavailable = ctx.simulators.unavailable
        guard !unavailable.isEmpty else { return CategoryResult(info: info) }
        return ctx.childItems(of: ctx.roots.home("\(coreSimulator)/Devices"), info: info, permission: .fullDiskAccess) { entry in
            guard entry.isDirectory, !entry.isSymlink, let device = unavailable[entry.name] else { return nil }
            return ItemTraits(title: device.name, detail: device.availabilityError ?? "Its runtime is no longer installed",
                              ownerBundleID: simulator.id, ownerName: simulator.name, risk: .review)
        }
    }

    /// Clones `xcodebuild test` makes for parallel runs (ticked after a day) and Swift Playgrounds devices (listed for
    /// review: whole devices with playground app data, not caches; M24b review). Titles from each device's own plist.
    static func simulatorClones(_ ctx: CleanupContext, info: CategoryInfo) -> CategoryResult {
        let parts: [(folder: String, label: String, stale: TimeInterval?, risk: Risk, owner: (id: String, name: String))] = [
            ("XCTestDevices", "Test device", testDeviceStale, .safe, xcode),
            ("XCPGDevices", "Playgrounds device", nil, .review, simulator),
        ]
        return ctx.merge(parts.map { part in
            ctx.childItems(of: ctx.roots.home("Library/Developer/\(part.folder)"), info: info, permission: .fullDiskAccess) { entry in
                guard entry.isDirectory, !entry.isSymlink else { return nil }
                let plist = BoundedPlist.read(entry.url.appendingPathComponent("device.plist").path)
                let name = plist?["name"] as? String ?? entry.name
                return ItemTraits(title: "\(part.label) · \(name)", ownerBundleID: part.owner.id, ownerName: part.owner.name,
                                  risk: part.risk, staleAfter: part.stale)
            }
        }, info: info)
    }

    /// `Caches/dyld/<host build>/<runtime>.<build>`: safe once simctl lists no runtime of that build. Without a list
    /// every one is safe, as before (the Simulator rebuilds them on its next launch).
    static func simulatorDyldCaches(_ ctx: CleanupContext, info: CategoryInfo) -> CategoryResult {
        let dyld = ctx.roots.home("\(coreSimulator)/Caches/dyld")
        guard case .listed(let hosts) = ctx.list(dyld) else { return CategoryResult(info: info) }
        let builds = ctx.simulators.runtimeBuilds
        var candidates: [Candidate] = []
        for host in hosts where host.isDirectory && !host.isSymlink {
            guard case .listed(let runtimes) = ctx.list(host.url) else { continue }
            for runtime in runtimes where runtime.isDirectory && !runtime.isSymlink {
                let installed = builds.contains(runtime.name)
                let detail = installed ? "Its runtime is installed" : (builds.isEmpty ? nil : "No runtime of this build is installed")
                let short = runtime.name.hasPrefix(runtimePrefix) ? String(runtime.name.dropFirst(runtimePrefix.count)) : runtime.name
                candidates.append(Candidate(
                    url: runtime.url, allowedRoot: dyld, isDirectory: true, modified: runtime.modified,
                    traits: ItemTraits(title: "Simulator · dyld · \(short)", detail: detail, ownerBundleID: simulator.id,
                                       ownerName: simulator.name, risk: installed ? .review : .safe)))
            }
        }
        return ctx.measure(candidates, info: info, dropEmpty: true)
    }
}
