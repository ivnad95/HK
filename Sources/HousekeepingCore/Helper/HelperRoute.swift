import Foundation

/// Whether Housekeeper's helper is on, and how to reach it. One instance per app (`TrashService.helper`), shared
/// with the admin-task call sites. Empty (nil) whenever the helper is off, not installed, or in a development root.
public final class HelperRoute: @unchecked Sendable {
    private let lock = NSLock()
    private var helper: (any PrivilegedHelping)?

    public init(_ helper: (any PrivilegedHelping)? = nil) { self.helper = helper }

    public var current: (any PrivilegedHelping)? { lock.withLock { helper } }
    public var isAvailable: Bool { current != nil }
    public func use(_ helper: (any PrivilegedHelping)?) { lock.withLock { self.helper = helper } }
}

extension HelperOperation {
    /// The helper operations that run exactly these commands, or nil when the step isn't one the helper does (then it
    /// keeps going through the administrator prompt). Only the closed set maps: flush DNS, free up RAM (purge),
    /// reindex Spotlight, thin local snapshots, forget receipts, remove saved Wi-Fi networks.
    public static func operations(for step: SystemStep) -> [HelperOperation]? {
        let commands = step.commands
        if commands == HelperCommands.flushDNS { return [.flushDNS] }
        if commands == HelperCommands.reindexSpotlight { return [.reindexSpotlight] }
        if commands == HelperCommands.purgeMemory { return [.purgeMemory] }
        var operations: [HelperOperation] = []
        for command in commands {
            let arguments = command.arguments
            switch (command.executable, arguments.first) {
            case (PackageReceipts.pkgutil, "--forget") where arguments.count == 2:
                operations.append(.forgetPackageReceipt(id: arguments[1]))
            case ("/usr/bin/tmutil", "thinlocalsnapshots") where arguments.count == 4 && arguments[1] == "/" && arguments[3] == "4":
                guard let bytes = Int64(arguments[2]) else { return nil }
                operations.append(.thinLocalSnapshots(bytes: bytes))
            case (WiFiScanner.networksetup, "-removepreferredwirelessnetwork") where arguments.count == 3:
                operations.append(.removeWiFiNetwork(ssid: arguments[2]))
            default:
                return nil
            }
        }
        return operations.isEmpty ? nil : operations
    }
}

/// Runs a confirmed system step through the helper (no password prompt). Stops at the first failure.
enum HelperSteps {
    static func perform(_ operations: [HelperOperation], via helper: any PrivilegedHelping) async -> StepOutcome {
        var messages: [String] = []
        for operation in operations {
            let reply = await runBlocking { helper.perform(HelperRequest(operation)) }
            guard reply.succeeded else { return .failed(reply.message) }
            if !reply.message.isEmpty { messages.append(reply.message) }
        }
        return .succeeded(messages.joined(separator: "\n"))
    }
}
