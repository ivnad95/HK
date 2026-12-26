import Foundation
import HousekeepingCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @State private var lastCleanup: HistoryEntry?
    @State private var memory: MemoryFigures?
    @State private var storageReveal: Double = 0

    private static let hardwareChip = HomeHardwareInfo.chipLabel()
    private let osVersionLabel: String = HomeHardwareInfo.osVersionLabel()

    @State private var showActivity = false

    @State private var hoveredModule: ModuleID?
    var body: some View {
        GeometryReader { bounds in
            let available = bounds.size.height - bounds.safeAreaInsets.bottom
            let compact = available < 680
            let contentWidth = min(1_200, max(0, bounds.size.width - 2 * Metrics.page))
            let narrow = contentWidth < 850
            let heroLayout = narrow
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.inner))
                : AnyLayout(HStackLayout(alignment: .center, spacing: Metrics.gap))
            let stageHeight = min(340, max(216, available - (compact ? 266 : 444)))
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 16 : 20) {
                    HStack(spacing: 12) {
                        header
                        systemOverviewButton
                        if compact {
                            Button { showActivity.toggle() } label: {
                                Label("Activity", systemImage: "waveform.path.ecg")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            .popover(isPresented: $showActivity) {
                                telemetryStrip.frame(idealWidth: 540, maxWidth: 640).padding()
                            }
                        }
                    }
                    heroLayout {
                        commandStage(compact: contentWidth < 1_040)
                        storagePanel
                            .padding(Metrics.control)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(width: narrow ? nil : min(436, contentWidth * 0.40))
                            .glassSurface(cornerRadius: 22, elevation: .rest)
                    }
                    .frame(minHeight: narrow ? nil : stageHeight)
                    .background {
                        if !opaque {
                            RadialGradient(colors: [Palette.pool.opacity(0.15), .clear],
                                           center: UnitPoint(x: 0.12, y: 0.5),
                                           startRadius: 8, endRadius: 285)
                                .allowsHitTesting(false)
                        }
                    }
                    HomeProCard()
                    quickActionsRow(compact: compact, narrow: narrow)
                    if !compact { telemetryStrip }
                }
                .padding(.horizontal, Metrics.page)
                .padding(.top, 6)
                .padding(.bottom, Metrics.inner)
                .frame(maxWidth: 1_200)
                .frame(minHeight: max(0, available), alignment: narrow || compact ? .top : .center)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .reportsDiskSpaceVisibility(model.diskSpace, as: "home")
        .onAppear {
            if reduceMotion {
                storageReveal = 1
            } else {
                Motion.perform(false, Motion.reveal) { storageReveal = 1 }
            }
        }
        .task {
            let history = model.history
            lastCleanup = await runBlocking {
                history.all.filter { ($0.module == .cleanup || $0.module == .smartCare) && $0.batch != nil }
                    .max(by: { $0.date < $1.date })
            }
            guard !model.roots.isOverridden else { return }
            memory = await runBlocking { MemoryFigures.read() }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: Metrics.inner) {
            VStack(alignment: .leading, spacing: 4) {
                Text("My Mac")
                    .font(TypeScale.page)
                    .tracking(-0.4)
                    .foregroundStyle(Palette.cream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
                    .accessibilityAddTraits(.isHeader)
                Text([Self.hardwareChip, osVersionLabel].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(Palette.secondary)
                    .font(TypeScale.lead)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
        }
    }

    // MARK: Interactive Mac Command Stage

    private func commandStage(compact: Bool) -> some View {
        HStack(spacing: 14) {
            Group {
                if reduceMotion { HomeMacIllustration() } else { HomeMacScene3D() }
            }
            .frame(width: compact ? 172 : 244, height: compact ? 122 : 178)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(scanStartsNewRun ? "Ready to scan" : "Scan in progress")
                    .font(TypeScale.title)
                    .foregroundStyle(Palette.cream)
                Text("Find files you can clear. You choose what moves to the \(TrashWording.name).")
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                scanMacButton.frame(maxWidth: 186).padding(.top, 6)
            }
        }
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var scanMacButton: some View {
        Button {
            Motion.perform(reduceMotion) {
                model.showModule(.smartCare)
                if scanStartsNewRun { model.flow(.smartCare)?.startScan() }
            }
        } label: {
            Label(scanStartsNewRun ? "Scan Mac" : "Resume Scan", systemImage: "sparkles")
                .font(TypeScale.bodyStrong)
                .foregroundStyle(Palette.onAccent)
                .padding(.horizontal, Metrics.header)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(
                    Capsule()
                        .fill(LinearGradient(colors: [Palette.pool, Palette.freeAction], startPoint: .top, endPoint: .bottom))
                )
                .overlay(Capsule().strokeBorder(.white.opacity(0.52), lineWidth: 1))
                .elevated(.rest, visible: true)
        }
        .buttonStyle(.plain)
        .pressable(in: Capsule())
        .accessibilityHint(scanStartsNewRun ? "Scans safely for items to review. Nothing is removed automatically." : "")
    }

    private var systemOverviewButton: some View {
        Button {
            Motion.perform(reduceMotion) {
                model.showModule(.smartCare)
            }
        } label: {
            Label("System Overview", systemImage: "gauge.with.dots.needle.33percent")
                .lineLimit(1)
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    private var scanStartsNewRun: Bool {
        guard let phase = model.flow(.smartCare)?.phase else { return true }
        return phase == .landing || phase == .results
    }

    // MARK: Mac Storage Panel

    private var storagePanel: some View {
        let reveal = reduceMotion ? 1.0 : storageReveal
        return VStack(alignment: .leading, spacing: Metrics.compact) {
            HStack {
                Text("Mac Storage")
                    .font(TypeScale.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let disk = model.diskSpace.disk {
                    Text("\(DiskSpaceFormat.bytes(disk.total)) Total")
                        .foregroundStyle(Palette.secondary)
                        .font(TypeScale.body)
                        .monospacedDigit()
                }
            }
            if let disk = model.diskSpace.disk, disk.total > 0 {
                HStack(spacing: Metrics.inner) {
                    capacityBar(disk: disk, trash: model.diskSpace.trash, reveal: reveal, height: 16, low: model.diskSpace.isLow)
                    // One shared rule for the used share: 100% only for a disk that is really full, an unknown reading
                    // is unknown, and the number VoiceOver reads is the number on screen.
                    let percent = DiskSpaceFormat.usedPercent(disk)
                    VStack(alignment: .trailing, spacing: 0) {
                        if let percent {
                            AnimatedPercentText(percent: Double(percent) * reveal)
                                .font(TypeScale.statValue)
                                .foregroundStyle(model.diskSpace.isLow ? Palette.warning : Palette.cream)
                        } else {
                            Text("–")
                                .font(TypeScale.statValue)
                                .foregroundStyle(Palette.secondary)
                        }
                        Text("Used")
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Storage used")
                    .accessibilityValue((percent.map { "\($0) percent" } ?? "not measured")
                                        + (model.diskSpace.isLow ? ", nearly full" : ""))
                }
                HStack(spacing: Metrics.section) {
                    storageLegend("Used", value: disk.used, color: model.diskSpace.isLow ? Palette.warning : Palette.freeAction)
                    storageLegend("Available", value: disk.available, color: Palette.mint)
                    if let trash = model.diskSpace.trash, trash.state == .measured, trash.bytes > 0 {
                        storageLegend("\(TrashWording.name)", value: trash.bytes, color: Palette.peach)
                    }
                }
            } else {
                Text(model.diskSpace.snapshot == nil ? "Reading disk capacity…" : "Disk capacity unavailable")
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.secondary)
            }
        }
        .padding(Metrics.inner)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func storageLegend(_ title: String, value: Int64, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(TypeScale.caption).foregroundStyle(Palette.secondary)
                Text(DiskSpaceFormat.bytes(value))
                    .font(TypeScale.bodyStrong)
                    .foregroundStyle(Palette.cream)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: value)
            }
        }
    }

    private func quickActionsRow(compact: Bool, narrow: Bool) -> some View {
        GlassGroup(spacing: Metrics.control) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 148), spacing: Metrics.control), count: narrow ? 2 : 4), spacing: Metrics.control) {
                quickTile(compact, .cleanup, title: "Clean up", subtitle: "Remove temporary files and cache",
                          emblem: .cleanup, tint: Palette.freeAction)
                quickTile(compact, .performance, title: "Performance", subtitle: "Run maintenance and check what starts up",
                          emblem: .performance, tint: Palette.turquoise)
                quickTile(compact, .protection, title: "Privacy", subtitle: "Review permissions and background items",
                          emblem: .protection, tint: Palette.vermilion)
                quickTile(compact, .applications, title: "Manage apps", subtitle: "Update, uninstall and remove leftovers",
                          emblem: .applications, tint: Palette.sunset)
            }
        }
    }

    private func quickTile(
        _ compact: Bool,
        _ module: ModuleID,
        title: String,
        subtitle: String,
        emblem: OpticalUtilityEmblem.Kind,
        tint: Color
    ) -> some View {
        Button {
            Motion.perform(reduceMotion) { model.showModule(module) }
        } label: {
            HStack(alignment: .center, spacing: 9) {
                OpticalUtilityEmblem(kind: emblem, accent: tint, size: compact ? 30 : 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(TypeScale.bodyStrong)
                        .foregroundStyle(Palette.cream)
                        .lineLimit(2)
                    Text(subtitle)
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(TypeScale.glyph)
                    .foregroundStyle(hoveredModule == module ? tint : Palette.secondary)
                    .offset(x: hoveredModule == module && !reduceMotion ? 3 : 0)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: hoveredModule == module)
                    .accessibilityHidden(true)
            }
            .padding(Metrics.control)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: compact ? 78 : 88, alignment: .leading)
            .glassSurface(cornerRadius: 20, tint: tint.opacity(0.12), interactive: true, elevation: .rest)
            .pressable(in: RoundedRectangle(cornerRadius: 20, style: .continuous), lift: false)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredModule = module }
            else if hoveredModule == module { hoveredModule = nil }
        }
        .help(subtitle)
        .accessibilityLabel(title)
        .accessibilityHint(subtitle)
    }

    // MARK: Bottom Telemetry Strip

    private var telemetryStrip: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Metrics.gap) {
                telemetryCards
            }
            VStack(alignment: .leading, spacing: Metrics.control) {
                telemetryCards
            }
        }
    }

    @ViewBuilder
    private var telemetryCards: some View {
        telemetryCard("Latest scan", tint: Palette.mint, symbol: "checkmark.circle.fill",
                      trailing: nil,
                      wave: false) {
            Text(model.settings.lastSmartCare.map { "Completed \(Format.date($0)) · review findings" } ?? "Not scanned yet · run a read-only scan")
        } action: {
            model.showModule(.smartCare)
        }

        telemetryCard("Last Cleanup", tint: Palette.peach, symbol: "paintbrush.pointed.fill",
                      trailing: lastCleanup.map { Format.bytes($0.bytes) },
                      wave: false) {
            if let lastCleanup {
                Text("\(Format.date(lastCleanup.date)) · moved to \(TrashWording.name)")
                    .monospacedDigit()
            } else {
                Text("All \(TrashWording.name) moves keep Undo history")
            }
        } action: {
            model.navigate(to: .history)
        }

        telemetryCard("Memory Usage", tint: Palette.turquoise, symbol: "memorychip.fill",
                      trailing: memory.map { $0.usedFraction.formatted(.percent.precision(.fractionLength(0))) },
                      wave: false) {
            if let memory {
                Text("\(Format.bytes(Int64(clamping: memory.used))) / \(Format.bytes(Int64(clamping: memory.physical)))")
                    .monospacedDigit()
            } else {
                Text("Open Resource Monitor")
            }
        } action: {
            model.showModule(.performance)
        }
    }

    private func telemetryCard<Content: View>(
        _ title: String,
        tint: Color,
        symbol: String,
        trailing: String? = nil,
        wave: Bool = false,
        @ViewBuilder content: () -> Content,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Motion.perform(reduceMotion) { action() }
        } label: {
            VStack(alignment: .leading, spacing: Metrics.compact) {
                HStack(spacing: Metrics.inner) {
                    IconTile(symbol: symbol, accent: tint, size: 34, prominent: true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(TypeScale.headline).foregroundStyle(Palette.cream)
                        content().font(TypeScale.caption).foregroundStyle(Palette.secondary)
                    }
                    Spacer(minLength: 4)
                    if let trailing {
                        Text(trailing)
                            .font(TypeScale.bodyStrong)
                            .monospacedDigit()
                            .foregroundStyle(Palette.cream)
                    }
                }
            }
            .padding(Metrics.control)
            .padding(.bottom, wave ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .background(alignment: .bottom) {
                if wave {
                    telemetryWave(tint: tint)
                        .frame(height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
            .glassSurface(cornerRadius: 20, tint: tint.opacity(0.14), interactive: true, elevation: .rest)
            .pressable(in: RoundedRectangle(cornerRadius: 20, style: .continuous), lift: false)
        }
        .buttonStyle(.plain)
    }

    private func telemetryWave(tint: Color) -> some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            guard w > 0, h > 0 else { return }
            var line = Path()
            line.move(to: CGPoint(x: 0, y: h * 0.65))
            line.addCurve(to: CGPoint(x: w * 0.35, y: h * 0.38),
                          control1: CGPoint(x: w * 0.12, y: h * 0.72),
                          control2: CGPoint(x: w * 0.24, y: h * 0.28))
            line.addCurve(to: CGPoint(x: w * 0.70, y: h * 0.56),
                          control1: CGPoint(x: w * 0.48, y: h * 0.50),
                          control2: CGPoint(x: w * 0.58, y: h * 0.68))
            line.addCurve(to: CGPoint(x: w, y: h * 0.28),
                          control1: CGPoint(x: w * 0.82, y: h * 0.42),
                          control2: CGPoint(x: w * 0.90, y: h * 0.18))

            var area = line
            area.addLine(to: CGPoint(x: w, y: h))
            area.addLine(to: CGPoint(x: 0, y: h))
            area.closeSubpath()

            context.fill(area, with: .linearGradient(
                Gradient(colors: [tint.opacity(0.32), tint.opacity(0.04)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            context.stroke(line, with: .color(tint.opacity(0.75)), lineWidth: 1.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// `low`: under a tenth free, so the used fill turns to the caution colour instead of the calm teal.
    private func capacityBar(disk: DiskStatus, trash: TrashStatus?, reveal: Double, height: CGFloat,
                             low: Bool = false) -> some View {
        let total = max(1.0, Double(disk.total))
        let trashBytes: Double = (trash?.state == .measured && (trash?.bytes ?? 0) > 0)
            ? Double(min(trash!.bytes, disk.used))
            : 0
        let usedOtherBytes = max(0, Double(disk.used) - trashBytes)
        let clampedReveal = min(max(0, reveal), 1)
        let usedFrac = min(1, max(0, (usedOtherBytes / total) * clampedReveal))
        let trashFrac = min(max(0, 1 - usedFrac), max(0, (trashBytes / total) * clampedReveal))

        return GeometryReader { geometry in
            let w = geometry.size.width
            let trashW = trashBytes > 0 ? min(w, max(4 * clampedReveal, w * trashFrac)) : 0
            let usedW = max(0, min(w - trashW, w * usedFrac))
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.mint.opacity(0.24))
                HStack(spacing: 1) {
                    if usedW > 0 {
                        Rectangle()
                            .fill(LinearGradient(colors: low ? [Palette.warning.opacity(0.85), Palette.warning]
                                                     : [Palette.freeAction, Palette.pool],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: usedW)
                    }
                    if trashW > 0 {
                        Rectangle()
                            .fill(Palette.peach)
                            .frame(width: trashW)
                    }
                }
                .clipShape(Capsule())
            }
            .overlay(Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.75))
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The used percent, counted up when the panel appears.
///
/// The count-up is decoration: it settles on the shared rule's whole percent (rounded down, so it never claims 100%
/// before the disk is really full), so the number on screen and the accessibility value always agree.
private struct AnimatedPercentText: View, Animatable {
    var percent: Double

    nonisolated var animatableData: Double {
        get { percent }
        set { percent = newValue }
    }

    var body: some View {
        Text("\(Int(max(0, percent).rounded(.down)))%")
            .monospacedDigit()
    }
}

private enum HomeHardwareInfo {
    static func osVersionLabel() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion)"
    }

    static func chipLabel() -> String? {
        guard let raw = sysctlString("machdep.cpu.brand_string")?
            .replacingOccurrences(of: "(R)", with: "")
            .replacingOccurrences(of: "(TM)", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }
}

struct HomeMacIllustration: View {
    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 7)
                    .fill(.black)
                    .overlay {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(LinearGradient(colors: [Color(hex: 0x264B4A), Palette.turquoise,
                                                          Color(hex: 0x122728), Color(hex: 0x0A1516)],
                                                 startPoint: .bottomLeading, endPoint: .topTrailing))
                            .overlay(alignment: .bottomLeading) {
                                Ellipse().fill(Palette.pool.opacity(0.45))
                                    .rotationEffect(.degrees(-19))
                                    .offset(x: -w * 0.13, y: h * 0.38)
                            }
                            .clipShape(.rect(cornerRadius: 5))
                            .overlay {
                                Image(systemName: "apple.logo")
                                    .font(.system(size: h * 0.28, weight: .medium))
                                    .foregroundStyle(Palette.cream)
                            }
                            .padding(3)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.62), lineWidth: 1))
                    .frame(width: w * 0.83, height: h * 0.91)
                UnevenRoundedRectangle(bottomLeadingRadius: 7, bottomTrailingRadius: 7)
                    .fill(LinearGradient(colors: [.white.opacity(0.94), .gray, .black], startPoint: .top, endPoint: .bottom))
                    .frame(width: w, height: h * 0.09)
            }
            .frame(maxWidth: .infinity)
        }
        .elevated(.rest)
        .accessibilityHidden(true)
    }
}
