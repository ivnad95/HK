import CoreWLAN
import Foundation

public enum WiFiSecurity: Sendable, Hashable {
    case open(String)
    case secure(String)
    case unknown

    public var isOpen: Bool { if case .open = self { true } else { false } }
    public var label: String {
        switch self {
        case .open(let text), .secure(let text): text
        case .unknown: "Security unknown"
        }
    }
}

public struct WiFiNetwork: Identifiable, Sendable, Hashable {
    public var id: String { ssid }
    public let ssid: String
    public let security: WiFiSecurity
}

public struct WiFiReport: Sendable {
    /// The Wi-Fi interface (e.g. en0); removal needs it.
    public var device: String?
    public var networks: [WiFiNetwork] = []
    public var note: String?
    public init() {}

    public var open: [WiFiNetwork] { networks.filter { $0.security.isOpen } }
    public var secure: [WiFiNetwork] { networks.filter { !$0.security.isOpen } }
}

/// Saved Wi-Fi networks, read-only. Names come from `networksetup`, security types from
/// CoreWLAN's profiles in the same order (macOS hides SSIDs from CoreWLAN without Location
/// access). The system's known-networks plist is used instead when it's readable (fixtures).
public struct WiFiScanner: Sendable {
    public let roots: Roots
    public let runner: any CommandRunning
    /// CWSecurity raw values of the saved profiles, in order, for an interface.
    public let securities: @Sendable (String) -> [Int]?

    public init(roots: Roots, runner: any CommandRunning,
                securities: @escaping @Sendable (String) -> [Int]? = WiFiScanner.coreWLANSecurities) {
        self.roots = roots
        self.runner = runner
        self.securities = securities
    }

    public static let networksetup = "/usr/sbin/networksetup"

    public func scan() async -> WiFiReport {
        var report = WiFiReport()
        let plist = roots.path("/Library/Preferences/com.apple.wifi.known-networks.plist")
        if let data = try? Data(contentsOf: plist) {
            report.networks = Self.parseKnownNetworks(data)
            report.device = await device() ?? "en0"
            return report
        }
#if HOUSEKEEPER_DEV
        // In a development root, never fall back to the real Mac's networks.
        if roots.isOverridden { report.note = "No saved networks in this development root."; return report }
#endif
        guard let device = await device() else { report.note = "This Mac has no Wi-Fi interface."; return report }
        report.device = device
        guard let result = try? await runner.run(Self.networksetup, ["-listpreferredwirelessnetworks", device]),
              result.succeeded else {
            report.note = "macOS didn't share the list of saved networks."
            return report
        }
        let names = Self.parsePreferred(result.stdout)
        let types = securities(device)
        let aligned = types?.count == names.count
        report.networks = names.enumerated().map { index, name in
            WiFiNetwork(ssid: name, security: aligned ? Self.classify(cwSecurity: types![index]) : .unknown)
        }
        if !aligned && !names.isEmpty { report.note = "macOS didn't share security types, so networks can't be split." }
        return report
    }

    func device() async -> String? {
        guard let result = try? await runner.run(Self.networksetup, ["-listallhardwareports"]), result.succeeded else { return nil }
        return Self.parseHardwarePorts(result.stdout)
    }

    /// The device line following `Hardware Port: Wi-Fi` (older systems: `AirPort`).
    public static func parseHardwarePorts(_ text: String) -> String? {
        var isWiFi = false
        for line in text.split(separator: "\n") {
            if line.hasPrefix("Hardware Port:") {
                let port = line.dropFirst("Hardware Port:".count).trimmingCharacters(in: .whitespaces)
                isWiFi = port == "Wi-Fi" || port == "AirPort"
            } else if isWiFi, line.hasPrefix("Device:") {
                return line.dropFirst("Device:".count).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    /// `Preferred networks on en0:` followed by one tab-indented SSID per line.
    public static func parsePreferred(_ text: String) -> [String] {
        text.split(separator: "\n").filter { !$0.hasPrefix("Preferred networks on") }
            .map { $0.hasPrefix("\t") ? String($0.dropFirst()) : $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// CWSecurity raw values → open or secure.
    public static func classify(cwSecurity raw: Int) -> WiFiSecurity {
        switch raw {
        case 0: .open("Open (no encryption)")
        case 14, 15: .open("Enhanced Open (encrypted, no password)")
        case 1: .secure("WEP (outdated)")
        case 2, 3: .secure("WPA Personal")
        case 4: .secure("WPA2 Personal")
        case 5: .secure("Personal")
        case 6: .secure("Dynamic WEP")
        case 7, 8: .secure("WPA Enterprise")
        case 9: .secure("WPA2 Enterprise")
        case 10: .secure("Enterprise")
        case 11: .secure("WPA3 Personal")
        case 12: .secure("WPA3 Enterprise")
        case 13: .secure("WPA2/WPA3 Personal")
        default: .unknown
        }
    }

    /// `SupportedSecurityTypes` strings from the known-networks plist.
    public static func classify(securityTypes: String) -> WiFiSecurity {
        let value = securityTypes.trimmingCharacters(in: .whitespaces)
        if value.isEmpty { return .unknown }
        let lowered = value.lowercased()
        if lowered == "open" || lowered == "none" { return .open("Open (no encryption)") }
        if lowered.hasPrefix("owe") { return .open("Enhanced Open (encrypted, no password)") }
        return .secure(value)
    }

    /// `wifi.network.ssid.<name>` → { SSID (data), SupportedSecurityTypes, … }.
    public static func parseKnownNetworks(_ data: Data) -> [WiFiNetwork] {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [] }
        return plist.compactMap { key, value -> WiFiNetwork? in
            guard let entry = value as? [String: Any] else { return nil }
            let ssid = (entry["SSID"] as? Data).flatMap { String(data: $0, encoding: .utf8) }
                ?? (key.hasPrefix("wifi.network.ssid.") ? String(key.dropFirst("wifi.network.ssid.".count)) : nil)
            guard let ssid, !ssid.isEmpty else { return nil }
            return WiFiNetwork(ssid: ssid, security: classify(securityTypes: entry["SupportedSecurityTypes"] as? String ?? ""))
        }
        .sorted { $0.ssid.localizedStandardCompare($1.ssid) == .orderedAscending }
    }

    /// Removing saved networks needs an administrator; one prompt for the whole selection.
    public static func removalStep(device: String, ssids: [String]) -> SystemStep {
        .admin(ssids.map { SystemCommand(networksetup, ["-removepreferredwirelessnetwork", device, $0]) })
    }

    public static let coreWLANSecurities: @Sendable (String) -> [Int]? = { device in
        guard let interface = CWWiFiClient.shared().interface(withName: device),
              let profiles = interface.configuration()?.networkProfiles.array as? [CWNetworkProfile] else { return nil }
        return profiles.map { $0.security.rawValue }
    }
}
