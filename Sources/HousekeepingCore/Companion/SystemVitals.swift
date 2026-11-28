import Darwin
import Foundation
import IOKit

// M20: live CPU, GPU and system figures for the menu-bar panel. All read-only, public APIs, no privileges.
// Ideas from Stats (MIT, Serhiy Mytrovtsiy): tick deltas and IOAccelerator statistics. See THIRD_PARTY_NOTICES.md.

/// One core's tick counters (`host_processor_info`). They're 32-bit and wrap, so deltas use wrapping arithmetic.
public struct CoreTicks: Sendable, Equatable {
    public var user: UInt32
    public var system: UInt32
    public var idle: UInt32
    public var nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

public enum CoreKind: String, Sendable { case performance, efficiency }

public struct CPUUsage: Sendable, Equatable {
    /// 0…1 across all cores.
    public let total: Double
    public let user: Double
    public let system: Double
    /// 0…1 per logical core, in core order.
    public let cores: [Double]
}

public enum CPULoad {
    public static func readTicks() -> [CoreTicks]? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)) }
        let states = Int(CPU_STATE_MAX)
        return (0..<Int(count)).map { core in
            func tick(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[core * states + Int(state)]) }
            return CoreTicks(user: tick(CPU_STATE_USER), system: tick(CPU_STATE_SYSTEM),
                             idle: tick(CPU_STATE_IDLE), nice: tick(CPU_STATE_NICE))
        }
    }

    /// Usage between two readings. Nil when the core count changed or nothing ticked.
    public static func usage(from old: [CoreTicks], to new: [CoreTicks]) -> CPUUsage? {
        guard !old.isEmpty, old.count == new.count else { return nil }
        var user: UInt64 = 0, system: UInt64 = 0, all: UInt64 = 0
        var cores: [Double] = []
        for (a, b) in zip(old, new) {
            let u = UInt64(b.user &- a.user) + UInt64(b.nice &- a.nice)
            let s = UInt64(b.system &- a.system)
            let total = u + s + UInt64(b.idle &- a.idle)
            cores.append(total == 0 ? 0 : Double(u + s) / Double(total))
            user += u
            system += s
            all += total
        }
        guard all > 0 else { return nil }
        return CPUUsage(total: Double(user + system) / Double(all), user: Double(user) / Double(all),
                        system: Double(system) / Double(all), cores: cores)
    }

    /// Each logical core's kind, from the device tree's `cluster-type` (E/P). Falls back to efficiency cores first,
    /// counted by `hw.perflevel1.logicalcpu`, which is how Apple silicon numbers them.
    public static func coreKinds(count: Int) -> [CoreKind] {
        if let kinds = deviceTreeKinds(), kinds.count == count { return kinds }
        let efficiency = sysctlInt("hw.perflevel1.logicalcpu") ?? 0
        return (0..<count).map { $0 < efficiency ? .efficiency : .performance }
    }

    private static func deviceTreeKinds() -> [CoreKind]? {
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard cpus != 0 else { return nil }
        defer { IOObjectRelease(cpus) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(cpus, kIODeviceTreePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var byID: [Int: CoreKind] = [:]
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer { IOObjectRelease(entry); entry = IOIteratorNext(iterator) }
            let type = IORegistryEntryCreateCFProperty(entry, "cluster-type" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Data
            let rawID = IORegistryEntryCreateCFProperty(entry, "logical-cpu-id" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue()
            guard let type, let first = type.first, let id = registryInt(rawID) else { continue }
            byID[id] = first == UInt8(ascii: "E") ? .efficiency : .performance
        }
        guard !byID.isEmpty, byID.keys.sorted() == Array(0..<byID.count) else { return nil }
        return (0..<byID.count).compactMap { byID[$0] }
    }

    /// A device-tree number: a number on current macOS, raw little-endian bytes on some machines.
    static func registryInt(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        guard let data = value as? Data, (1...8).contains(data.count) else { return nil }
        return data.reversed().reduce(0) { $0 << 8 | Int($1) }
    }
}

public struct GPUFigures: Sendable, Equatable {
    /// 0…1.
    public let load: Double
    public let renderer: Double?
    public let tiler: Double?
    /// Unified memory the GPU is using, in bytes.
    public let memoryInUse: UInt64?

    public init(load: Double, renderer: Double?, tiler: Double?, memoryInUse: UInt64?) {
        self.load = load
        self.renderer = renderer
        self.tiler = tiler
        self.memoryInUse = memoryInUse
    }
}

public enum GPUStats {
    /// The busiest accelerator's figures (Apple silicon has one), or nil when the registry has none.
    public static func read() -> GPUFigures? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: GPUFigures?
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }
            let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any]
            if let stats, let figures = parse(stats), figures.load >= (best?.load ?? -1) { best = figures }
        }
        return best
    }

    /// Reads the percentages (0…100) and the memory figure from `PerformanceStatistics`.
    public static func parse(_ stats: [String: Any]) -> GPUFigures? {
        func percent(_ key: String) -> Double? { (stats[key] as? NSNumber).map { min(max($0.doubleValue, 0), 100) / 100 } }
        guard let load = percent("Device Utilization %") ?? percent("GPU Activity(%)") else { return nil }
        return GPUFigures(load: load, renderer: percent("Renderer Utilization %"), tiler: percent("Tiler Utilization %"),
                          memoryInUse: (stats["In use system memory"] as? NSNumber)?.uint64Value)
    }
}

public enum ThermalPressure: String, Sendable {
    case nominal, fair, serious, critical

    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .serious
        }
    }

    public var title: String { rawValue.capitalized }
}

public struct SystemLoad: Sendable, Equatable {
    /// 1, 5 and 15 minute load averages.
    public let averages: [Double]
    public let uptime: TimeInterval
    public let thermal: ThermalPressure

    public static func read(now: Date = Date()) -> SystemLoad {
        var loads = [Double](repeating: 0, count: 3)
        let got = getloadavg(&loads, 3)
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        let booted = sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0
            ? Date(timeIntervalSince1970: TimeInterval(boot.tv_sec)) : now
        return SystemLoad(averages: got == 3 ? loads : [], uptime: max(0, now.timeIntervalSince(booted)),
                          thermal: ThermalPressure(ProcessInfo.processInfo.thermalState))
    }
}

func sysctlInt(_ name: String) -> Int? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
}
