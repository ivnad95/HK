import HousekeepingCore
import SwiftUI

// M20: the panel's tab bar and the Live tab: a grid of live tiles and the selected tile's detail card.

/// Live · Clean · Drives. Drives appears only while a drive is connected.
struct CompanionTabBar: View {
    @Bindable var vitals: CompanionVitals
    let drives: Int
    private var selectionTint: Color { Palette.mint }
    @Namespace private var selection
    @Environment(\.reduceMotionEffective) private var reduceMotion

    private var tabs: [CompanionVitals.Tab] { drives > 0 ? CompanionVitals.Tab.allCases : [.live, .clean] }

    var body: some View {
        GlassGroup { bar }
        // `initial`: also when the panel opens with the last drive ejected while it was closed.
        .onChange(of: drives, initial: true) { _, count in if count == 0 && vitals.tab == .drives { vitals.tab = .live } }
    }

    private var bar: some View {
        HStack(spacing: Metrics.tight) {
            ForEach(tabs, id: \.self) { tab in
                let isOn = vitals.shownTab(drives: drives) == tab
                Button {
                    Motion.perform(reduceMotion, Motion.snappy) { vitals.tab = tab }
                } label: {
                    HStack(spacing: Metrics.inset) {
                        Image(systemName: symbol(tab)).font(TypeScale.caption.weight(.semibold))
                        if tab != .drives { Text(title(tab)).font(TypeScale.label.weight(.semibold)) }
                        if tab == .drives {
                            Text("\(drives)").font(TypeScale.fine.weight(.bold)).monospacedDigit()
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Palette.cream.opacity(0.14)))
                        }
                    }
                    .foregroundStyle(isOn ? CompanionInk.primary : CompanionInk.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Metrics.inset)
                    .tabGlass(selected: isOn, accent: selectionTint, id: "tab", in: selection)
                    .background { if isOn, !GlassSupport.isLiquid { highlight } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(tab))
                .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(3)
        .background(Capsule().fill(Palette.cream.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Palette.cream.opacity(0.08), lineWidth: 1))
    }

    /// The selected tab's capsule before macOS 26: the accent wash sliding by matched geometry (on 26 the label
    /// itself is glass, see `tabGlass`).
    private var highlight: some View {
        Capsule().fill(selectionTint.opacity(0.2))
            .overlay(Capsule().strokeBorder(selectionTint.opacity(0.45), lineWidth: 1))
            .matchedGeometryEffect(id: "tab", in: selection)
    }

    private func title(_ tab: CompanionVitals.Tab) -> String {
        switch tab {
        case .live: "Live"
        case .clean: "Clean"
        case .drives: "Drives"
        }
    }

    private func symbol(_ tab: CompanionVitals.Tab) -> String {
        switch tab {
        case .live: "waveform.path.ecg"
        case .clean: "sparkles"
        case .drives: "externaldrive"
        }
    }
}

/// The Live tab: tiles (up to 3 per row) and the detail of the selected one.
struct CompanionLiveTab: View {
    let companion: CompanionModel
    let rows: MenuBarSettings
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let vitals = companion.live.vitals
        let shown = CompanionVitals.tiles(rows, hasBattery: vitals.hasBattery)
        // From `shown` directly (not `vitals.tiles`, which follows a moment later), so the first frame is complete.
        let detail = CompanionVitals.detail(selected: vitals.selected, tiles: shown)
        VStack(spacing: CompanionPopoverView.gap) {
            if shown.isEmpty {
                CompanionCard {
                    Label("Every live figure is turned off. Turn them on in Settings → Menu.", systemImage: "eye.slash")
                        .font(TypeScale.note).foregroundStyle(CompanionInk.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                // Rows of up to 3; a short last row stretches its tiles to the full width (7 tiles: 3 + 3 + 1).
                VStack(spacing: Metrics.compact) {
                    ForEach(Array(stride(from: 0, to: shown.count, by: 3)), id: \.self) { start in
                        HStack(spacing: Metrics.compact) {
                            ForEach(shown[start..<min(start + 3, shown.count)], id: \.self) { vital in
                                VitalTile(vital: vital, live: companion.live, space: model.diskSpace,
                                          pressure: companion.status?.memory, isSelected: detail == vital) {
                                    Motion.perform(reduceMotion, Motion.snappy) { vitals.selected = vital }
                                }
                            }
                        }
                    }
                }
            }
            if let detail {
                Group {
                    switch detail {
                    case .cpu: CompanionCPUCard(live: companion.live)
                    case .gpu: CompanionGPUCard(vitals: vitals)
                    case .temperature: CompanionSensorsCard(vitals: vitals)
                    case .battery: CompanionBatteryCard(vitals: vitals, live: companion.live)
                    case .memory: CompanionMemoryCard(pressure: companion.status?.memory, live: companion.live)
                    case .network: CompanionNetworkCard(live: companion.live)
                    case .disk: CompanionDiskCard(space: model.diskSpace, alertBelow: nil, cleaner: companion.cleaner, live: companion.live)
                    }
                }
                .id(detail)
                .transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: detail)
        // The sampler reads only what these tiles need.
        .onChange(of: shown, initial: true) { _, tiles in vitals.tiles = tiles }
    }
}

/// One live figure: symbol and name, the value, and a sparkline or a short line under it.
private struct VitalTile: View {
    let vital: CompanionVitals.Vital
    let live: CompanionLiveModel
    let space: DiskSpaceModel
    let pressure: MemoryPressure?
    let isSelected: Bool
    let select: () -> Void
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let content = tileContent()
        Button(action: select) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: content.symbol).font(TypeScale.micro).foregroundStyle(content.tint)
                    Text(content.title).font(TypeScale.micro).foregroundStyle(CompanionInk.muted)
                        .lineLimit(1)
                }
                let valueLabel = Text(content.value)
                    .font(TypeScale.panelStat).monospacedDigit()
                    .foregroundStyle(CompanionInk.primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if vital == .network {
                    valueLabel
                } else {
                    valueLabel.gatedRollingNumber(CompanionFigure.rollKey(content.value),
                                                  minimumDelta: vital == .disk ? 0.5 : 5)
                }
                if let history = content.history {
                    Sparkline(history: history, tint: content.tint, ceiling: content.ceiling, minimumCeiling: content.minimumCeiling)
                        .frame(height: 16)
                } else {
                    HStack(spacing: Metrics.compact) {
                        Text(content.detail).font(TypeScale.fine).foregroundStyle(CompanionInk.muted).lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if let fraction = content.fraction {
                            Capsule().fill(Palette.cream.opacity(0.09))
                                .overlay(alignment: .leading) {
                                    GeometryReader { geometry in
                                        Capsule().fill(content.tint.opacity(0.85))
                                            .frame(width: max(4, geometry.size.width * min(max(fraction, 0), 1)))
                                    }
                                }
                                .frame(minWidth: 24, maxWidth: 72)
                                .frame(height: 4)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(height: 16, alignment: .leading)
                }
            }
            .padding(.horizontal, 9).padding(.vertical, Metrics.compact)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous)
                .fill(Palette.cream.opacity(isSelected ? 0.1 : hovering ? 0.07 : 0.045)))
            .overlay(RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous)
                .strokeBorder(isSelected ? content.tint.opacity(0.75) : Palette.cream.opacity(0.07), lineWidth: isSelected ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: Metrics.panelRowRadius, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
        .accessibilityLabel("\(content.title), \(content.spoken)")
        .accessibilityHint("Shows the details below")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    private struct Content {
        var symbol: String
        var title: String
        var value: String
        var tint: Color
        var history: SampleHistory?
        var ceiling: Double?
        var minimumCeiling: Double = 1
        var detail = ""
        /// A thin used bar beside the detail (the disk tile, M25): the wide last tile has the room for it.
        var fraction: Double?
        var spoken: String
    }

    private func tileContent() -> Content {
        let vitals = live.vitals
        switch vital {
        case .cpu:
            let value = vitals.cpu.map { Format.percent($0.total) } ?? "–"
            return Content(symbol: "cpu", title: "CPU", value: value, tint: CompanionTint.cpu, history: vitals.cpuHistory,
                           ceiling: 1, spoken: value)
        case .gpu:
            let value = vitals.gpu.map { Format.percent($0.load) } ?? "–"
            return Content(symbol: "square.stack.3d.forward.dottedline", title: "GPU", value: value, tint: CompanionTint.gpu,
                           history: vitals.gpu == nil ? nil : vitals.gpuHistory, ceiling: 1, detail: "Not reported", spoken: value)
        case .memory:
            let value = live.memory.map { Format.percent($0.usedFraction) } ?? "–"
            return Content(symbol: "memorychip", title: "Memory", value: value,
                           tint: pressure.map(CompanionTint.pressure) ?? CompanionTint.memory,
                           history: live.memoryHistory, ceiling: 1, spoken: "\(value) used")
        case .temperature:
            let hottest = vitals.sensors?.chipHottest
            let value = hottest.map { Self.celsius($0) } ?? (vitals.sensorsAvailable ? "–" : "n/a")
            return Content(symbol: "thermometer.medium", title: "Temp", value: value,
                           tint: hottest.map(CompanionTint.temperature) ?? CompanionTint.heat,
                           history: vitals.sensorsAvailable ? vitals.temperatureHistory : nil, ceiling: nil,
                           minimumCeiling: 100, detail: "Not reported", spoken: hottest.map { "\(Int($0.rounded())) degrees Celsius" } ?? "not reported")
        case .network:
            let down = live.rate.map { Format.rate($0.download) } ?? "–"
            let up = live.rate.map { "↑ " + Format.rate($0.upload) } ?? ""
            return Content(symbol: "arrow.down.circle", title: "Network", value: down, tint: CompanionTint.download,
                           detail: up, spoken: "download \(down), upload \(up)")
        case .battery:
            let battery = vitals.battery
            let value = battery.map { Format.percent($0.level) } ?? "–"
            let detail = battery.map { Self.batteryLine($0) } ?? ""
            return Content(symbol: battery?.state == .charging ? "battery.100percent.bolt" : "battery.75percent", title: "Battery",
                           value: value, tint: CompanionTint.battery, detail: detail, spoken: "\(value), \(detail)")
        case .disk:
            let disk = space.disk
            let free = disk.map { Format.bytes(Int64($0.available)) } ?? "–"
            // The shared rule, so this tile and the disk card never disagree about the used share.
            let used = DiskSpaceFormat.usedPercent(disk)
            let detail = disk.map { "free of \(DiskSpaceFormat.bytes($0.total)) · \(DiskSpaceFormat.usedPercentText(disk)) used" } ?? "free"
            let spoken = used.map { "\(free) free, \($0) percent used" } ?? "\(free) free, the used share is unknown"
            return Content(symbol: "internaldrive", title: "Disk", value: free, tint: CompanionTint.disk,
                           detail: detail, fraction: DiskSpaceFormat.usedRingFraction(disk), spoken: spoken)
        }
    }

    static func celsius(_ value: Double) -> String { "\(Int(value.rounded())) °C" }

    static func batteryLine(_ battery: BatteryStatus) -> String {
        switch battery.state {
        case .charging: battery.watts.map { "\(Int(abs($0).rounded())) W in" } ?? "Charging"
        case .charged: "Charged"
        case .onPowerNotCharging: "On power"
        case .discharging: battery.minutesRemaining.map { CompanionBatteryCard.duration($0) + " left" } ?? "On battery"
        }
    }
}

extension Format {
    /// A 0…1 fraction as "42 %" (clamped).
    static func percent(_ fraction: Double) -> String { "\(Int((min(max(fraction, 0), 1) * 100).rounded())) %" }

    /// "1.8 MB/s".
    static func rate(_ bytesPerSecond: Double) -> String {
        bytesPerSecond < 1_000 ? "\(Int(max(bytesPerSecond, 0))) B/s" : bytes(Int64(bytesPerSecond)) + "/s"
    }
}
