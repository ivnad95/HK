import Foundation
import IOKit
import IOKit.ps
import os

/// M20: the internal battery, read-only, from public IOKit power-source APIs and the AppleSmartBattery registry entry.
public struct BatteryStatus: Sendable, Equatable {
    public enum State: String, Sendable { case charging, charged, discharging, onPowerNotCharging }

    /// 0…1.
    public let level: Double
    public let state: State
    /// Watts into (positive) or out of (negative) the battery, from voltage × current.
    public let watts: Double?
    /// Minutes to full or to empty, when macOS has an estimate.
    public let minutesRemaining: Int?
    public let cycles: Int?
    /// Full-charge capacity as a share of the design capacity, when macOS reports both.
    public let health: Double?

    public static func read() -> BatteryStatus? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        let battery = list.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
            .first { ($0[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType }
        guard let battery else { return nil }
        return parse(source: battery, registry: registry())
    }

    /// Pure: a power-source description plus the AppleSmartBattery properties (may be empty).
    public static func parse(source: [String: Any], registry: [String: Any]) -> BatteryStatus? {
        guard let current = source[kIOPSCurrentCapacityKey] as? Int, let maximum = source[kIOPSMaxCapacityKey] as? Int,
              maximum > 0 else { return nil }
        let charging = source[kIOPSIsChargingKey] as? Bool ?? false
        let onAC = (source[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        let charged = source[kIOPSIsChargedKey] as? Bool ?? false
        let state: State = charging ? .charging : onAC ? (charged ? .charged : .onPowerNotCharging) : .discharging
        let minutes = (charging ? source[kIOPSTimeToFullChargeKey] : source[kIOPSTimeToEmptyKey]) as? Int
        var watts: Double?
        // The current is signed, but the registry may hand it over as an unsigned 64-bit number: read the bits as Int64.
        if let millivolts = (registry["Voltage"] as? NSNumber)?.int64Value,
           let milliamps = ((registry["InstantAmperage"] ?? registry["Amperage"]) as? NSNumber)?.int64Value {
            watts = Double(millivolts) * Double(milliamps) / 1_000_000
        }
        var health: Double?
        if let full = registry["AppleRawMaxCapacity"] as? Int, let design = registry["DesignCapacity"] as? Int, design > 0 {
            health = min(Double(full) / Double(design), 1)
        }
        return BatteryStatus(level: min(Double(current) / Double(maximum), 1), state: state, watts: watts,
                             minutesRemaining: minutes.flatMap { $0 > 0 ? $0 : nil },
                             cycles: registry["CycleCount"] as? Int, health: health)
    }

    // MARK: Registry (M26, P12)

    /// Keys that change with every reading: read per call, one small CF object each.
    static let liveKeys = ["Voltage", "InstantAmperage", "Amperage"]
    /// Keys that don't change while the app runs (cycles move by one every day or two): read once per session.
    static let staticKeys = ["CycleCount", "AppleRawMaxCapacity", "DesignCapacity"]

    /// The AppleSmartBattery service and its fixed figures, found once per session.
    struct Session: Sendable {
        let service: io_service_t
        let fixed: [String: Int]
    }

    private static let session = OSAllocatedUnfairLock<Session?>(initialState: nil)

    /// The six keys `parse` reads, through `IORegistryEntryCreateCFProperty` per key. Before M26 every read copied the
    /// whole AppleSmartBattery dictionary (`IORegistryEntryCreateCFProperties`: ~100 keys, nested arrays) every 3 s.
    private static func registry() -> [String: Any] {
        guard let session = openSession() else { return [:] }
        var values: [String: Any] = session.fixed
        for key in liveKeys {
            if let value = property(key, of: session.service) { values[key] = value }
        }
        // The service went away (or the handle is stale): match it again on the next read.
        if values["Voltage"] == nil { closeSession() }
        return values
    }

    private static func openSession() -> Session? {
        session.withLock { current in
            if let current { return current }
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            guard service != 0 else { return nil }
            var fixed: [String: Int] = [:]
            for key in staticKeys {
                if let value = (property(key, of: service) as? NSNumber)?.intValue { fixed[key] = value }
            }
            current = Session(service: service, fixed: fixed)
            return current
        }
    }

    private static func closeSession() {
        session.withLock { current in
            if let current { IOObjectRelease(current.service) }
            current = nil
        }
    }

    static func property(_ key: String, of service: io_service_t) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
