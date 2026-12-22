import Darwin
import HousekeepingCore
import SwiftUI

// M20: detail cards for the Live tab's CPU, GPU, Temperatures and Battery tiles.

enum ChipInfo {
    /// "Apple M4 Pro".
    static let name: String = sysctlString("machdep.cpu.brand_string").flatMap { $0.isEmpty ? nil : $0 } ?? "This Mac"
}

/// Label on the left, value on the right, an optional thin bar underneath.
private struct MetricRow: View {
    let label: String
    let value: String
    var fraction: Double?
    var tint: Color = CompanionTint.cpu
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.tight) {
            HStack(spacing: Metrics.inset) {
                Text(label).font(TypeScale.note).foregroundStyle(CompanionInk.secondary).lineLimit(1)
                Spacer(minLength: 6)
                if let note { Text(note).font(TypeScale.footnote).foregroundStyle(CompanionInk.muted).monospacedDigit() }
                Text(value).font(TypeScale.label.weight(.semibold)).monospacedDigit().foregroundStyle(CompanionInk.primary)
                    .gatedRollingNumber(CompanionFigure.rollKey(value))
            }
            if let fraction {
                Capsule().fill(Palette.cream.opacity(0.08)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { geometry in
                            Capsule().fill(tint.opacity(0.85))
                                .frame(width: max(4, geometry.size.width * min(max(fraction, 0), 1)))
                        }
                    }
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// M25: the number inside a formatted figure ("47 %" → 47, "1.2 W" → 1.2): the key a rolling label animates on.
enum CompanionFigure {
    // ponytail: digits-only parse; "1 h 12 m" rolls as 112, which only mis-sets the roll direction at an hour boundary.
    static func rollKey(_ text: String) -> Double {
        Double(text.filter { $0.isNumber || $0 == "." }) ?? 0
    }
}

private final class RollGate {
    var lastRolled: Double?
    var trigger = 0
}

private struct GatedRollingNumber: ViewModifier {
    let value: Double
    let minimumDelta: Double
    let relativeThreshold: Double
    @State private var gate = RollGate()
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func body(content: Content) -> some View {
        let shouldRoll = nextShouldRoll()
        // A soft fade, not a digit roll. `.numericText` morphs every digit of every live figure, and that morph is
        // expensive: measured inside the app, the panel spent ~290 ms of CPU per 1.5 s tick on the morphs — more
        // than the sampling and the rest of the rendering put together (the same measurement put the whole tick at
        // ~360 ms with the morph and ~70 ms with the fade). The fade keeps the "this number just changed" cue for a
        // fraction of the work, and the gate below still decides when a change is worth showing.
        content
            .contentTransition(shouldRoll ? .opacity : .identity)
            .animation(shouldRoll ? .easeOut(duration: 0.18) : nil, value: gate.trigger)
    }

    private func nextShouldRoll() -> Bool {
        guard !reduceMotion else {
            gate.lastRolled = value
            return false
        }
        guard let last = gate.lastRolled else {
            gate.lastRolled = value
            return false
        }
        let threshold = max(abs(last) * relativeThreshold, minimumDelta)
        guard abs(value - last) >= threshold else { return false }
        gate.lastRolled = value
        gate.trigger &+= 1
        return true
    }
}

extension View {
    /// Rolls digits only when `value` shifts significantly and Reduce Motion is off.
    func gatedRollingNumber(_ value: Double, minimumDelta: Double = 5, relativeThreshold: Double = 0.15) -> some View {
        modifier(GatedRollingNumber(value: value, minimumDelta: minimumDelta, relativeThreshold: relativeThreshold))
    }
}

// MARK: CPU

struct CompanionCPUCard: View {
    let live: CompanionLiveModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let vitals = live.vitals
        let usage = vitals.cpu
        let kinds = vitals.coreKinds
        let performance = kinds.filter { $0 == .performance }.count
        let efficiency = kinds.count - performance
        CompanionCard {
            CompanionCardHeader(symbol: "cpu", tint: CompanionTint.cpu, title: "CPU",
                                subtitle: Self.subtitle(performance: performance, efficiency: efficiency)) {
                CompanionBadge(text: usage.map { Format.percent($0.total) } ?? "…", tint: CompanionTint.cpu)
            }
            HStack(alignment: .bottom, spacing: Metrics.inner) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("User \(usage.map { Format.percent($0.user) } ?? "–")")
                    Text("System \(usage.map { Format.percent($0.system) } ?? "–")")
                }
                .font(TypeScale.caption).monospacedDigit().foregroundStyle(CompanionInk.secondary)
                Sparkline(history: vitals.cpuHistory, tint: CompanionTint.cpu, ceiling: 1).frame(height: 34)
            }
            if let usage, usage.cores.count == kinds.count {
                // One row of bars on a Mac with a single kind of core (Intel).
                CoreBars(title: efficiency == 0 ? "Cores" : "Performance",
                         values: zip(kinds, usage.cores).filter { $0.0 == .performance }.map(\.1), tint: CompanionTint.cpu)
                CoreBars(title: "Efficiency", values: zip(kinds, usage.cores).filter { $0.0 == .efficiency }.map(\.1),
                         tint: CompanionTint.efficiency)
            }
            if let load = vitals.load {
                HStack {
                    if load.averages.count == 3 {
                        Text("Load " + load.averages.map { String(format: "%.1f", $0) }.joined(separator: " · "))
                            .help("Average number of tasks running or waiting over 1, 5 and 15 minutes")
                    }
                    Spacer()
                    Text("Up " + Self.uptime(load.uptime))
                }
                .font(TypeScale.caption).monospacedDigit().foregroundStyle(CompanionInk.muted)
            }
            if !vitals.topApps.isEmpty {
                CompanionDivider()
                Text("Using the most CPU").font(TypeScale.caption.weight(.semibold)).foregroundStyle(CompanionInk.secondary)
                let peak = vitals.topApps.map(\.percent).max() ?? 1
                ForEach(vitals.topApps) { app in
                    MemoryAppRow(live: live, app: MemoryApp(pid: app.pid, bundleID: app.bundleID, name: app.name, footprint: 0),
                                 share: app.percent / max(peak, 1), value: app.percent, format: { "\(Int($0.rounded())) %" },
                                 tint: CompanionTint.cpu)
                }
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: vitals.topApps)
    }

    /// "Apple M4 Pro · 10 P + 4 E cores"; "Intel… · 8 cores" where all cores are one kind.
    static func subtitle(performance: Int, efficiency: Int) -> String {
        switch (performance, efficiency) {
        case (0, 0): ChipInfo.name
        case (_, 0): "\(ChipInfo.name) · \(performance) cores"
        default: "\(ChipInfo.name) · \(performance) P + \(efficiency) E cores"
        }
    }

    static func uptime(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60), hours = minutes / 60, days = hours / 24
        return days > 0 ? "\(days) d \(hours % 24) h" : hours > 0 ? "\(hours) h \(minutes % 60) m" : "\(minutes) m"
    }
}

/// One cluster's cores as small vertical bars.
private struct CoreBars: View {
    let title: String
    let values: [Double]
    let tint: Color
    private static let barHeight: CGFloat = 26

    var body: some View {
        if !values.isEmpty {
            HStack(alignment: .bottom, spacing: Metrics.compact) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(TypeScale.micro).foregroundStyle(CompanionInk.secondary)
                    Text("\(values.count) cores · \(Format.percent(values.reduce(0, +) / Double(values.count)))")
                        .font(TypeScale.fine).monospacedDigit().foregroundStyle(CompanionInk.muted)
                }
                .frame(width: 84, alignment: .leading)
                // M26 (P9): the bars have a fixed height, so each level is a plain frame (no GeometryReader per core).
                HStack(alignment: .bottom, spacing: Metrics.tight) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Palette.cream.opacity(0.08))
                            .overlay(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(tint.opacity(0.45 + 0.55 * value))
                                    .frame(height: max(3, Self.barHeight * min(max(value, 0), 1)))
                            }
                            .frame(width: 11, height: Self.barHeight)
                    }
                    Spacer(minLength: 0)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title) cores, \(values.count), average \(Format.percent(values.reduce(0, +) / Double(values.count)))")
        }
    }
}

// MARK: GPU

struct CompanionGPUCard: View {
    let vitals: CompanionVitals

    var body: some View {
        let gpu = vitals.gpu
        CompanionCard {
            CompanionCardHeader(symbol: "square.stack.3d.forward.dottedline", tint: CompanionTint.gpu, title: "GPU",
                                subtitle: "\(ChipInfo.name) graphics") {
                CompanionBadge(text: gpu.map { Format.percent($0.load) } ?? "…", tint: CompanionTint.gpu)
            }
            if let gpu {
                Sparkline(history: vitals.gpuHistory, tint: CompanionTint.gpu, ceiling: 1).frame(height: 40)
                if let renderer = gpu.renderer {
                    MetricRow(label: "Rendering", value: Format.percent(renderer), fraction: renderer, tint: CompanionTint.gpu)
                }
                if let tiler = gpu.tiler {
                    MetricRow(label: "Geometry (tiler)", value: Format.percent(tiler), fraction: tiler, tint: CompanionTint.gpu)
                }
                if let memory = gpu.memoryInUse {
                    let installed = ProcessInfo.processInfo.physicalMemory
                    MetricRow(label: "Memory in use", value: Format.memory(memory),
                              fraction: installed > 0 ? Double(memory) / Double(installed) : nil, tint: CompanionTint.gpu,
                              note: "shared with apps")
                }
            } else {
                Text("This Mac doesn't report its graphics load to apps.")
                    .font(TypeScale.note).foregroundStyle(CompanionInk.muted)
            }
        }
    }
}

// MARK: Temperatures and fans

struct CompanionSensorsCard: View {
    let vitals: CompanionVitals

    var body: some View {
        let thermal = vitals.load?.thermal
        CompanionCard {
            CompanionCardHeader(symbol: "thermometer.medium", tint: CompanionTint.heat, title: "Temperatures",
                                subtitle: thermal.map { "Thermal pressure: \($0.title)" } ?? "Thermal pressure") {
                if let thermal { CompanionBadge(text: thermal.title, tint: Self.tint(thermal)) }
            }
            if !vitals.sensorsAvailable {
                Text("This Mac doesn't report its temperatures to apps.")
                    .font(TypeScale.note).foregroundStyle(CompanionInk.muted)
            } else if let sensors = vitals.sensors {
                ForEach(sensors.temperatures, id: \.group) { reading in
                    MetricRow(label: Self.label(reading.group), value: "\(Int(reading.hottest.rounded())) °C",
                              fraction: reading.hottest / 110, tint: CompanionTint.temperature(reading.hottest),
                              note: "avg \(Int(reading.average.rounded()))°")
                }
                CompanionDivider()
                if sensors.fans.isEmpty {
                    Label("No fans reported", systemImage: "fanblades")
                        .font(TypeScale.note).foregroundStyle(CompanionInk.muted)
                } else {
                    ForEach(sensors.fans) { fan in
                        MetricRow(label: sensors.fans.count == 1 ? "Fan" : "Fan \(fan.id + 1)",
                                  value: "\(fan.rpm < 50 ? 0 : Int(fan.rpm.rounded())) rpm", fraction: fan.fraction,
                                  tint: CompanionTint.download, note: "\(Int((fan.fraction * 100).rounded())) %")
                    }
                }
                Text("The hottest sensor in each part of the chip; the average is in grey.")
                    .font(TypeScale.fine).foregroundStyle(CompanionInk.muted)
            } else {
                HStack(spacing: Metrics.compact) {
                    CompanionWorkingSymbol(symbol: "thermometer.medium", tint: CompanionTint.heat, size: 20)
                    Text("Reading sensors…").font(TypeScale.caption).foregroundStyle(CompanionInk.muted)
                }
            }
        }
    }

    static func label(_ group: SMCDecoding.Group) -> String {
        switch group {
        case .cpu: "CPU"
        case .cpuPerformance: "CPU performance cores"
        case .cpuEfficiency: "CPU efficiency cores"
        case .gpu: "GPU"
        case .battery: "Battery"
        }
    }

    static func tint(_ thermal: ThermalPressure) -> Color {
        switch thermal {
        case .nominal: CompanionTint.memory
        case .fair: CompanionTint.wired
        case .serious: CompanionTint.heat
        case .critical: CompanionTint.critical
        }
    }
}

// MARK: Battery

struct CompanionBatteryCard: View {
    let vitals: CompanionVitals
    /// M23: lists the apps billed the most energy; nil leaves the card as it was.
    var live: CompanionLiveModel? = nil

    var body: some View {
        let battery = vitals.battery
        CompanionCard {
            CompanionCardHeader(symbol: battery?.state == .charging ? "battery.100percent.bolt" : "battery.75percent",
                                tint: CompanionTint.battery, title: "Battery", subtitle: battery.map(Self.state) ?? "Reading…",
                                working: battery == nil) {
                CompanionBadge(text: battery.map { Format.percent($0.level) } ?? "…", tint: CompanionTint.battery)
            }
            if let battery {
                MetricRow(label: "Charge", value: Format.percent(battery.level), fraction: battery.level,
                          tint: battery.level < 0.15 && battery.state == .discharging ? CompanionTint.critical : CompanionTint.battery)
                if let watts = battery.watts, abs(watts) >= 0.5 {
                    MetricRow(label: watts > 0 ? "Power in" : "Power out", value: String(format: "%.1f W", abs(watts)))
                }
                if let minutes = battery.minutesRemaining {
                    MetricRow(label: battery.state == .charging ? "Until full" : "Time left", value: Self.duration(minutes))
                }
                if let cycles = battery.cycles { MetricRow(label: "Charge cycles", value: "\(cycles)") }
                if let health = battery.health {
                    MetricRow(label: "Capacity vs. new", value: Format.percent(health), fraction: health,
                              tint: CompanionTint.battery)
                }
            }
            if let live {
                CompanionResourceApps(title: "Using the most energy", live: live, apps: live.energyApps,
                                      tint: CompanionTint.battery, format: { String(format: "%.1f W", $0) })
            }
        }
    }

    static func state(_ battery: BatteryStatus) -> String {
        switch battery.state {
        case .charging: "Charging"
        case .charged: "Fully charged"
        case .onPowerNotCharging: "On power, not charging"
        case .discharging: "On battery"
        }
    }

    /// "1 h 12 m", "45 m".
    static func duration(_ minutes: Int) -> String { minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) m" : "\(minutes) m" }
}
