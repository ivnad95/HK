import Foundation
import IOKit

// M20: temperatures and fans from the System Management Controller, READ-ONLY.
// The AppleSMC user client is opened with public IOKit calls; the message layout is undocumented but stable and widely
// used (Stats, MIT, Serhiy Mytrovtsiy, reads it the same way; see THIRD_PARTY_NOTICES.md). This file can only send the
// read, key-info and key-by-index commands: there is no write command in the code at all.

/// One raw SMC value: its type code (e.g. "flt ") and bytes.
public struct SMCValue: Sendable, Equatable {
    public let type: String
    public let bytes: [UInt8]
}

/// Which key scheme the SMC uses: it differs between Intel and the Apple-silicon generations.
public enum ChipFamily: Sendable, Equatable {
    case intel
    /// M1 = 1, M2 = 2…; 0 when the generation can't be read (treated like the newest known one).
    case apple(generation: Int)

    public static let current = ChipFamily(brand: sysctlString("machdep.cpu.brand_string") ?? "")

    /// From `machdep.cpu.brand_string`: "Apple M4 Pro", "Intel(R) Core(TM) i7-9750H…".
    public init(brand: String) {
        if brand.contains("Intel") {
            self = .intel
        } else if let range = brand.range(of: "Apple M") {
            self = .apple(generation: Int(brand[range.upperBound...].prefix { $0.isNumber }) ?? 0)
        } else {
            self = .apple(generation: 0)
        }
    }
}

public enum SMCDecoding {
    /// What a temperature sensor measures. `cpu` is used where the keys don't tell the core kinds apart.
    public enum Group: String, Sendable, CaseIterable {
        case cpu, cpuPerformance, cpuEfficiency, gpu, battery
    }

    /// Sensor types that hold temperatures: a float on Apple silicon, signed fixed point (8.8) on Intel.
    public static let temperatureTypes: Set<String> = ["flt ", "sp78"]

    /// Readings outside this range (°C) are sensor noise, not temperatures.
    public static let plausible: ClosedRange<Double> = 5...130

    public static func value(_ raw: SMCValue) -> Double? {
        let b = raw.bytes
        func be(_ count: Int) -> UInt64? {
            guard b.count >= count else { return nil }
            return b.prefix(count).reduce(0) { $0 << 8 | UInt64($1) }
        }
        switch raw.type {
        case "flt ":
            guard b.count >= 4 else { return nil }
            let value = Double(b.withUnsafeBytes { $0.loadUnaligned(as: Float32.self) }) // little-endian on Apple silicon
            return value.isFinite ? value : nil
        // Explicit conversions: `.map(Double.init)` would pick `Double(bitPattern:)` for a UInt64.
        case "ui8 ": return be(1).map { Double($0) }
        case "ui16": return be(2).map { Double($0) }
        case "ui32": return be(4).map { Double($0) }
        case "sp78": return be(2).map { Double(Int16(bitPattern: UInt16($0))) / 256 }
        case "fpe2": return be(2).map { Double($0) / 4 }
        default: return nil
        }
    }

    /// The group of a temperature key, by its leading letters. Only M4 Pro is checked on hardware here; the other
    /// schemes follow the key lists Stats (MIT) publishes:
    /// - Intel: TC… CPU, TG… GPU;
    /// - M1 and M2: Tp… are all CPU cores (the efficiency cores are Tp keys too, so they aren't split), Tg… GPU;
    /// - M3: Te… efficiency, Tf0…/Tf4… performance, Tf1…/Tf2… and Tg… GPU;
    /// - M4 and later: Tp… performance, Te… efficiency, Tg… GPU.
    /// TB… is the battery everywhere.
    public static func group(of key: String, chip: ChipFamily = .current) -> Group? {
        let two = key.prefix(2), three = key.prefix(3)
        if two == "TB" { return .battery }
        switch chip {
        case .intel:
            return two == "TC" ? .cpu : two == "TG" ? .gpu : nil
        case .apple(let generation) where generation == 1 || generation == 2:
            return two == "Tp" ? .cpu : two == "Tg" ? .gpu : nil
        case .apple(3):
            if two == "Te" { return .cpuEfficiency }
            if three == "Tf0" || three == "Tf4" { return .cpuPerformance }
            return three == "Tf1" || three == "Tf2" || two == "Tg" ? .gpu : nil
        case .apple:
            return two == "Tp" ? .cpuPerformance : two == "Te" ? .cpuEfficiency : two == "Tg" ? .gpu : nil
        }
    }

    static func fourCC(_ key: String) -> UInt32 { key.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }

    static func string(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }
}

/// The AppleSMC connection. Reading only.
final class SMCConnection {
    /// The only commands this type can send.
    enum Command: UInt8, CaseIterable { case readKey = 5, keyFromIndex = 8, keyInfo = 9 }

    private var connection: io_connect_t = 0
    private static let messageSize = 80

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }

    deinit { IOServiceClose(connection) }

    /// A key's size and type; they never change, so readers keep them.
    struct KeyInfo: Equatable {
        let size: Int
        let type: String
    }

    func info(_ key: String) -> KeyInfo? {
        var message = [UInt8](repeating: 0, count: Self.messageSize)
        put(&message, 0, SMCDecoding.fourCC(key))
        message[42] = Command.keyInfo.rawValue
        return call(message).map { KeyInfo(size: Int(min(get($0, 28), 32)), type: SMCDecoding.string(get($0, 32))) }
    }

    func read(_ key: String, info: KeyInfo) -> SMCValue? {
        var message = [UInt8](repeating: 0, count: Self.messageSize)
        put(&message, 0, SMCDecoding.fourCC(key))
        put(&message, 28, UInt32(info.size))
        message[42] = Command.readKey.rawValue
        guard let reply = call(message) else { return nil }
        return SMCValue(type: info.type, bytes: Array(reply[48..<48 + info.size]))
    }

    func read(_ key: String) -> SMCValue? { info(key).flatMap { read(key, info: $0) } }

    func key(at index: Int) -> String? {
        var message = [UInt8](repeating: 0, count: Self.messageSize)
        put(&message, 44, UInt32(index))
        message[42] = Command.keyFromIndex.rawValue
        return call(message).map { SMCDecoding.string(get($0, 0)) }
    }

    var keyCount: Int { read("#KEY").flatMap(SMCDecoding.value).map(Int.init) ?? 0 }

    private func call(_ message: [UInt8]) -> [UInt8]? {
        var input = message
        var output = [UInt8](repeating: 0, count: Self.messageSize)
        var size = Self.messageSize
        // Selector 2 handles one message; the command byte (offset 42) is always one of `Command`.
        let status = IOConnectCallStructMethod(connection, 2, &input, Self.messageSize, &output, &size)
        return status == KERN_SUCCESS && output[40] == 0 ? output : nil
    }

    private func put(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt32) {
        for i in 0..<4 { bytes[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
    }

    private func get(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << (8 * $1) }
    }
}

public struct TemperatureReading: Sendable, Equatable {
    public let group: SMCDecoding.Group
    public let hottest: Double
    public let average: Double
    public let sensors: Int
}

public struct FanReading: Sendable, Equatable, Identifiable {
    public let id: Int
    public let rpm: Double
    public let minimum: Double
    public let maximum: Double
    /// 0…1 of the range between minimum and maximum (0 when idle at or below the minimum).
    public var fraction: Double { maximum > minimum ? min(max((rpm - minimum) / (maximum - minimum), 0), 1) : 0 }
}

public struct SensorSnapshot: Sendable, Equatable {
    public let temperatures: [TemperatureReading]
    public let fans: [FanReading]

    public func reading(_ group: SMCDecoding.Group) -> TemperatureReading? { temperatures.first { $0.group == group } }

    /// The hottest of CPU and GPU, for the tile.
    public var chipHottest: Double? {
        temperatures.filter { $0.group != .battery }.map(\.hottest).max()
    }

    /// Groups readings by family, dropping implausible values; families with nothing left are left out.
    public static func summarise(_ values: [(key: String, celsius: Double)], chip: ChipFamily = .current) -> [TemperatureReading] {
        var byGroup: [SMCDecoding.Group: [Double]] = [:]
        for (key, celsius) in values where SMCDecoding.plausible.contains(celsius) {
            if let group = SMCDecoding.group(of: key, chip: chip) { byGroup[group, default: []].append(celsius) }
        }
        return SMCDecoding.Group.allCases.compactMap { group in
            guard let list = byGroup[group], let hottest = list.max() else { return nil }
            return TemperatureReading(group: group, hottest: hottest, average: list.reduce(0, +) / Double(list.count),
                                      sensors: list.count)
        }
    }
}

/// Opens the SMC while the panel shows temperatures. The temperature keys are found once per run (one pass over every
/// key, about 60 ms, off the main thread) and then only those are read, one call each (their size and type are kept).
/// An empty pass isn't remembered, so a reader opened later looks again.
public final class SensorReader: @unchecked Sendable {
    typealias Key = (name: String, info: SMCConnection.KeyInfo)

    private let smc: SMCConnection
    private let keys: [Key]
    private let fans: [(id: Int, actual: Key, minimum: Key?, maximum: Key?)]
    private let readLock = NSLock()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var discovered: [Key]?

    public init?(chip: ChipFamily = .current) {
        guard let smc = SMCConnection() else { return nil }
        self.smc = smc
        if let known = Self.lock.withLock({ Self.discovered }) {
            keys = known
        } else {
            var found: [Key] = []
            for index in 0..<smc.keyCount {
                guard let name = smc.key(at: index), SMCDecoding.group(of: name, chip: chip) != nil,
                      let info = smc.info(name), SMCDecoding.temperatureTypes.contains(info.type) else { continue }
                found.append((name, info))
            }
            keys = found
            if !found.isEmpty { Self.lock.withLock { Self.discovered = found } }
        }
        let fanCount = smc.read("FNum").flatMap(SMCDecoding.value).map { Int(min(max($0, 0), 8)) } ?? 0
        fans = (0..<fanCount).compactMap { id in
            func key(_ suffix: String) -> Key? { smc.info("F\(id)\(suffix)").map { ("F\(id)\(suffix)", $0) } }
            return key("Ac").map { (id, $0, key("Mn"), key("Mx")) }
        }
    }

    public var hasSensors: Bool { !keys.isEmpty }

    public func read() -> SensorSnapshot {
        readLock.withLock {
            func value(_ key: Key?) -> Double? { key.flatMap { smc.read($0.name, info: $0.info) }.flatMap(SMCDecoding.value) }
            let values = keys.compactMap { key in value(key).map { (key: key.name, celsius: $0) } }
            let readings = fans.compactMap { fan -> FanReading? in
                guard let rpm = value(fan.actual), (0...20_000).contains(rpm) else { return nil }
                return FanReading(id: fan.id, rpm: rpm, minimum: value(fan.minimum) ?? 0, maximum: value(fan.maximum) ?? 0)
            }
            return SensorSnapshot(temperatures: SensorSnapshot.summarise(values), fans: readings)
        }
    }
}

public func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
    return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
}
