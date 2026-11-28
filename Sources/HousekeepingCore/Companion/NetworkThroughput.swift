import Darwin
import Foundation
import SystemConfiguration

/// Byte counters of one network interface at one moment. Read-only.
public struct InterfaceCounters: Sendable, Equatable {
    public let name: String
    public let received: UInt64
    public let sent: UInt64

    public init(name: String, received: UInt64, sent: UInt64) {
        self.name = name
        self.received = received
        self.sent = sent
    }
}

/// Every counted interface's counters at one moment (`time` is monotonic seconds).
public struct NetworkSample: Sendable, Equatable {
    public let time: TimeInterval
    public let interfaces: [String: InterfaceCounters]

    public init(time: TimeInterval, interfaces: [InterfaceCounters]) {
        self.time = time
        self.interfaces = Dictionary(interfaces.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

/// Download and upload speed in bytes per second.
public struct NetworkRate: Sendable, Equatable {
    public let download: Double
    public let upload: Double

    public init(download: Double, upload: Double) {
        self.download = download
        self.upload = upload
    }

    public static let zero = NetworkRate(download: 0, upload: 0)

    /// M26: a direction counts as changed when it moved by a tenth of its previous value and at least 1 KB/s.
    public static let materialFraction = 0.1
    public static let materialBytesPerSecond = 1_024.0

    /// True when either direction changed materially (the Live badge pulses on these, not on every sample).
    /// The first rate after none always counts.
    public func differsMaterially(from previous: NetworkRate?) -> Bool {
        guard let previous else { return true }
        return Self.isMaterial(from: previous.download, to: download) || Self.isMaterial(from: previous.upload, to: upload)
    }

    static func isMaterial(from old: Double, to new: Double) -> Bool {
        abs(new - old) >= max(old * materialFraction, materialBytesPerSecond)
    }
}

/// Rate maths between two samples. The kernel's per-interface counters in `if_data` are 32-bit, so they wrap
/// at 4 GiB (every ~34 s at 1 Gbit/s); an interface that goes away and comes back starts again from zero.
public enum NetworkRates {
    public static let counterModulus: UInt64 = 1 << 32
    /// 20 Gbit/s: above any Mac network port bar Thunderbolt networking. A larger step means the counter was reset
    /// (or the interface replaced), not traffic, so it counts as 0 rather than a multi-gigabyte spike.
    public static let maxPlausibleBytesPerSecond: Double = 2.5e9

    /// Bytes counted between two readings of one counter: allows one wrap, and reads a reset as 0
    /// (the new value becomes the baseline) rather than a spike.
    public static func delta(from old: UInt64, to new: UInt64, elapsed: TimeInterval,
                             modulus: UInt64 = counterModulus) -> UInt64 {
        let limit = maxPlausibleBytesPerSecond * max(elapsed, 0.001)
        if new >= old {
            let step = new - old
            return Double(step) <= limit ? step : 0
        }
        guard old < modulus else { return 0 } // can't be a wrap of a counter this wide
        let wrapped = (modulus - old) + new
        return Double(wrapped) <= limit ? wrapped : 0
    }

    /// Summed over interfaces present in both samples. A new interface only sets its baseline; one that
    /// disappeared is dropped. Nil when no time has passed.
    public static func rate(from previous: NetworkSample, to current: NetworkSample,
                            modulus: UInt64 = counterModulus) -> NetworkRate? {
        let elapsed = current.time - previous.time
        guard elapsed > 0 else { return nil }
        var received: UInt64 = 0
        var sent: UInt64 = 0
        for (name, now) in current.interfaces {
            guard let before = previous.interfaces[name] else { continue }
            received += delta(from: before.received, to: now.received, elapsed: elapsed, modulus: modulus)
            sent += delta(from: before.sent, to: now.sent, elapsed: elapsed, modulus: modulus)
        }
        return NetworkRate(download: Double(received) / elapsed, upload: Double(sent) / elapsed)
    }
}

/// Which interfaces count towards the totals: physical links that are up (Wi-Fi, Ethernet, Thunderbolt).
/// Loopback, VPN tunnels (their traffic is already counted on the physical link), bridges and Apple's
/// peer-to-peer and internal links (AirDrop, Sidecar, NAN) are left out.
public enum NetworkInterfaceFilter {
    static let excludedPrefixes = ["lo", "awdl", "llw", "nan", "anpi", "ap", "bridge", "utun", "ipsec", "gif", "stf",
                                   "vmenet", "vnic", "feth"]
    static let ethernetType: UInt8 = 0x06 // IFT_ETHER (Wi-Fi reports as Ethernet too)

    public static func counts(name: String, flags: UInt32, type: UInt8) -> Bool {
        let upAndRunning = UInt32(IFF_UP | IFF_RUNNING)
        guard flags & upAndRunning == upAndRunning, flags & UInt32(IFF_LOOPBACK) == 0 else { return false }
        guard type == ethernetType else { return false }
        return !excludedPrefixes.contains { name.hasPrefix($0) }
    }
}

/// The interface carrying the default route, with its System Settings name ("Wi-Fi").
public struct ActiveInterface: Sendable, Equatable {
    public let bsdName: String
    public let displayName: String?

    public init(bsdName: String, displayName: String?) {
        self.bsdName = bsdName
        self.displayName = displayName
    }

    /// "Wi-Fi · en0", or just "en0" when macOS has no name for it.
    public var label: String { displayName.map { "\($0) · \(bsdName)" } ?? bsdName }

    /// `PrimaryInterface` from the global IPv4 (or IPv6) state dictionary.
    public static func primaryName(ipv4: [String: Any]?, ipv6: [String: Any]?) -> String? {
        for state in [ipv4, ipv6] {
            if let name = state?["PrimaryInterface"] as? String, !name.isEmpty { return name }
        }
        return nil
    }
}

/// Reads interface counters (`getifaddrs`, AF_LINK `if_data`) and the primary interface (System Configuration).
/// Read-only; nothing here changes network settings.
public enum NetworkCounters {
    public static func read(time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> NetworkSample {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else {
            coreLog.error("getifaddrs failed: \(String(cString: strerror(errno)), privacy: .public)")
            return NetworkSample(time: time, interfaces: [])
        }
        defer { freeifaddrs(head) }
        var counters: [InterfaceCounters] = []
        var cursor = head
        while let entry = cursor?.pointee {
            cursor = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  let data = entry.ifa_data else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            let name = String(cString: entry.ifa_name)
            guard NetworkInterfaceFilter.counts(name: name, flags: entry.ifa_flags, type: stats.ifi_type) else { continue }
            counters.append(InterfaceCounters(name: name, received: UInt64(stats.ifi_ibytes), sent: UInt64(stats.ifi_obytes)))
        }
        return NetworkSample(time: time, interfaces: counters)
    }

    public static func activeInterface() -> ActiveInterface? {
        guard let store = SCDynamicStoreCreate(nil, "Housekeeper" as CFString, nil, nil) else {
            coreLog.notice("network state unavailable: \(String(cString: SCErrorString(SCError())), privacy: .public)")
            return nil
        }
        func state(_ key: String) -> [String: Any]? { SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] }
        guard let name = ActiveInterface.primaryName(ipv4: state("State:/Network/Global/IPv4"),
                                                     ipv6: state("State:/Network/Global/IPv6")) else { return nil }
        let all = (SCNetworkInterfaceCopyAll() as NSArray as? [SCNetworkInterface]) ?? []
        let match = all.first { SCNetworkInterfaceGetBSDName($0) as String? == name }
        return ActiveInterface(bsdName: name, displayName: match.flatMap { SCNetworkInterfaceGetLocalizedDisplayName($0) as String? })
    }
}

/// The last `capacity` values of a live reading, oldest first. `sequence` counts every value ever added,
/// so a view can tell a new sample from a re-render.
public struct SampleHistory: Sendable, Equatable {
    public let capacity: Int
    public private(set) var values: [Double] = []
    public private(set) var sequence = 0

    public init(capacity: Int) { self.capacity = max(2, capacity) }

    public mutating func append(_ value: Double) {
        values.append(value.isFinite ? max(0, value) : 0)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
        sequence += 1
    }

    public mutating func removeAll() {
        values.removeAll()
        sequence += 1
    }

    public var latest: Double? { values.last }
    public var peak: Double { values.max() ?? 0 }
}
