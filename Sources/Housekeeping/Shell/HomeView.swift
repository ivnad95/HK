import Foundation
import HousekeepingCore
import SwiftUI

/// HouseKeeper Interactive Mac Command Centre:
/// sculpted glass command stage with interactive 3D MacBook Pro and live diagnostic HUD on the left,
/// multi-segment Mac Storage + 2x2 Optical Utility command grid on the right, and a 3-card live telemetry strip.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @State private var lastCleanup: HistoryEntry?
    @State private var memory: MemoryFigures?
    @State private var storageReveal: Double = 0

    private let hardwareChip: String? = HomeHardwareInfo.chipLabel()
    private let osVersionLabel: String = HomeHardwareInfo.osVersionLabel()

    @State private var showActivity = false

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.height - bounds.safeAreaInsets.bottom < 710
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 10 : Metrics.inner) {
                    HStack {
                        header
                        if compact {
                            Button { showActivity.toggle() } label: {
                                Label("Activity", systemImage: "waveform.path.ecg")
                            }
                            .popover(isPresented: $showActivity) {
                                telemetryStrip.frame(width: 760).padding()
                            }
                        }
                    }
                        .staggeredAppear(0)

                    HomeProCard()

                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: Metrics.inner) {
                            commandStage(compact: compact)
                                .frame(minWidth: 320, idealWidth: 368, maxWidth: 420)
                            VStack(alignment: .leading, spacing: Metrics.compact) {
                                storagePanel
                                quickActionsRow(compact: compact)
                            }
                            .frame(minWidth: 440, maxWidth: .infinity)
                        }
                        VStack(alignment: .leading, spacing: Metrics.inner) {
                            commandStage(compact: compact)
                            storagePanel
                            quickActionsRow(compact: compact)
                        }
                    }
                    .staggeredAppear(1)

                    if !compact { telemetryStrip.staggeredAppear(2) }
                }
                .padding(.horizontal, Metrics.page)
                .padding(.top, 6)
                .padding(.bottom, Metrics.inner)
                .frame(maxWidth: 1_280)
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
                (Text("Welcome to ").foregroundStyle(Palette.cream)
                 + Text("HouseKeeper").foregroundStyle(Palette.peach))
                    .font(.system(size: 36, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
                    .accessibilityAddTraits(.isHeader)
                Text(lastCleanup.map { "Last cleanup moved \(Format.bytes($0.bytes)) to the \(TrashWording.name) on \(Format.date($0.date)). Review anything before it moves." }
                     ?? "See what’s taking up space, and review everything before it moves.")
                    .foregroundStyle(Palette.secondary)
                    .font(TypeScale.lead)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
        }
    }

    // MARK: Interactive Mac Command Stage

    private func commandStage(compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : Metrics.inner) {
            HStack(spacing: Metrics.inset) {
                Image(systemName: "macbook")
                    .font(TypeScale.captionStrong)
                    .foregroundStyle(Palette.pool)
                    .accessibilityHidden(true)
                Text([hardwareChip, osVersionLabel].compactMap { $0 }.joined(separator: " · "))
                    .font(TypeScale.label)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }

            ZStack {
                if !opaque {
                    Ellipse()
                        .fill(
                            RadialGradient(
                                colors: [Palette.pool.opacity(0.24), Palette.turquoise.opacity(0.08), .clear],
                                center: .center,
                                startRadius: 10,
                                endRadius: 118
                            )
                        )
                        .frame(width: compact ? 160 : 224, height: compact ? 84 : 132)
                        .allowsHitTesting(false)
                }
                HomeMacScene3D()
                    .frame(width: compact ? 136 : 196, height: compact ? 84 : 122)
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 3) {
                Text(scanStartsNewRun ? "Ready to Scan" : "System Overview")
                    .font(TypeScale.headline)
                    .foregroundStyle(Palette.cream)
                    .accessibilityAddTraits(.isHeader)
                Text(scanStartsNewRun
                     ? "Inspect junk, memory pressure, and privacy safely."
                     : "Return to your active System Overview run.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Metrics.inset) {
                if let memory {
                    hudPill(
                        symbol: "memorychip",
                        text: "RAM \(memory.usedFraction.formatted(.percent.precision(.fractionLength(0))))",
                        tint: Palette.turquoise
                    )
                }
                hudPill(
                    symbol: "checkmark.shield",
                    text: "Nothing moves without review",
                    tint: Palette.freeAction
                )
            }
            .frame(maxWidth: .infinity)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: Metrics.compact) {
                    scanMacButton
                    systemOverviewButton
                }
                VStack(spacing: Metrics.compact) {
                    scanMacButton
                    systemOverviewButton
                }
            }
        }
        .padding(compact ? 12 : Metrics.card)
        .frame(maxWidth: .infinity)
        .glassSurface(cornerRadius: Metrics.cardRadius, tint: Palette.pool.opacity(0.14), elevation: .raised)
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
                .overlay(Capsule().strokeBorder(.white.opacity(0.42), lineWidth: 0.9))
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

    private func hudPill(symbol: String, text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(TypeScale.glyph)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(TypeScale.captionStrong)
                .foregroundStyle(Palette.cream)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(
            Capsule()
                .fill(opaque ? Palette.backgroundDeep : Palette.backgroundInk.opacity(0.45))
        )
        .overlay(Capsule().strokeBorder(Palette.stroke, lineWidth: 0.75))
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
                Label("Mac Storage", systemImage: "square.stack.3d.up.fill")
                    .font(TypeScale.title)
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
        .glassSurface(cornerRadius: Metrics.cardRadius, tint: Palette.pool.opacity(0.14), elevation: .raised)
        .cardHover(Palette.pool, cornerRadius: Metrics.cardRadius)
    }

    private func storageLegend(_ title: String, value: Int64, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(TypeScale.caption).foregroundStyle(Palette.secondary)
                Text(DiskSpaceFormat.bytes(value)).font(TypeScale.bodyStrong).foregroundStyle(Palette.cream).monospacedDigit()
            }
        }
    }

    // MARK: 2x2 Optical Utility Command Cards

    private func quickActionsRow(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: Metrics.compact) {
            Text("Quick Actions")
                .font(TypeScale.title)
                .accessibilityAddTraits(.isHeader)
            GlassGroup(spacing: Metrics.control) {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: Metrics.control),
                        GridItem(.flexible(), spacing: Metrics.control)
                    ],
                    spacing: Metrics.control
                ) {
                    quickTile(compact, .cleanup, title: "Clean Junk", subtitle: "Remove temporary files and cache",
                              emblem: .cleanup, tint: Palette.freeAction)
                    quickTile(compact, .performance, title: "Boost Performance", subtitle: "Run maintenance and check what starts up",
                              emblem: .performance, tint: Palette.turquoise)
                    quickTile(compact, .protection, title: "Privacy & access", subtitle: "Review permissions and background items",
                              emblem: .protection, tint: Palette.vermilion)
                    quickTile(compact, .applications, title: "Manage Apps", subtitle: "Update, uninstall and remove leftovers",
                              emblem: .applications, tint: Palette.sunset)
                }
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
            HStack(alignment: .center, spacing: Metrics.inner) {
                OpticalUtilityEmblem(kind: emblem, accent: tint, size: compact ? 30 : 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(TypeScale.bodyStrong)
                        .foregroundStyle(Palette.cream)
                        .lineLimit(1)
                    if !compact {
                        Text(subtitle)
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(TypeScale.glyph)
                    .foregroundStyle(Palette.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(Metrics.control)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: compact ? 50 : 74, alignment: .leading)
            .glassSurface(cornerRadius: 20, tint: tint.opacity(0.24), interactive: true, elevation: .rest)
            .cardHover(tint, cornerRadius: 20)
            .pressable(in: RoundedRectangle(cornerRadius: 20, style: .continuous), lift: false)
        }
        .buttonStyle(.plain)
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
                      trailing: model.settings.lastSmartCare.map { Format.date($0) },
                      wave: false) {
            Text(model.settings.lastSmartCare.map { "Completed \(Format.date($0)) · review findings" } ?? "Not scanned yet · run a read-only scan")
        } action: {
            model.showModule(.smartCare)
        }

        telemetryCard("Last Cleanup", tint: Palette.peach, symbol: "paintbrush.pointed.fill",
                      trailing: lastCleanup.map { Format.bytes($0.bytes) },
                      wave: true) {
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
                      wave: true) {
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
