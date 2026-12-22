import AppKit
import HousekeepingCore
import SwiftUI

/// Memory: pressure, used and compressed figures, a live sparkline, and the apps holding the most memory with
/// Quit. Quitting apps is what really frees memory; the purge ("Free Up RAM") is in Quick Actions (M17), with copy
/// that says its gain is temporary.
struct CompanionMemoryCard: View {
    let pressure: MemoryPressure?
    let live: CompanionLiveModel
    @Environment(\.companionOpenCount) private var openCount
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let level = pressure ?? .unknown
        let figures = live.memory
        let showApps = live.showsApps
        CompanionCard {
            CompanionCardHeader(symbol: "memorychip", tint: CompanionTint.memory, title: "Memory",
                                subtitle: ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory),
                                                                    countStyle: .memory) + " installed") {
                CompanionBadge(text: pressure == nil ? "…" : level.title, tint: CompanionTint.pressure(level))
                    .help(explanation(level))
                    .accessibilityLabel("Memory pressure \(level.title)")
            }
            HStack(alignment: .bottom, spacing: Metrics.inner) {
                VStack(alignment: .leading, spacing: Metrics.pair) {
                    if let figures {
                        HStack(alignment: .firstTextBaseline, spacing: Metrics.tight) {
                            // M26 (P9): `numericText` rolls the digits; the counting version ran ByteCountFormatter
                            // on every animation frame.
                            Text(Format.memory(figures.used))
                                .gatedRollingNumber(Double(figures.used), minimumDelta: 256 * 1024 * 1024, relativeThreshold: 0.08)
                                .font(TypeScale.cardStat)
                                .foregroundStyle(CompanionInk.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .id(openCount)
                            Text("used").font(TypeScale.label.weight(.semibold)).foregroundStyle(CompanionInk.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        Text("\(Int((figures.usedFraction * 100).rounded()))% in use"
                             + (figures.swapUsed > 0 ? " · Swap \(Format.memory(figures.swapUsed))" : ""))
                            .font(TypeScale.caption).monospacedDigit().foregroundStyle(CompanionInk.muted).lineLimit(1)
                    } else {
                        Text("Reading…").font(TypeScale.cardStat).foregroundStyle(CompanionInk.muted)
                            .workingText()
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                Sparkline(history: live.memoryHistory, tint: CompanionTint.pressure(level == .unknown ? .normal : level), ceiling: 1)
                    .frame(width: 104, height: 36)
                    .id(openCount)
            }
            if let figures {
                CompositionBar(parts: parts(figures))
                Legend(figures: figures)
            }
            CompanionDivider()
            FreeMemoryToggle(showApps: showApps) {
                Motion.perform(reduceMotion, Motion.spring) { live.showsApps.toggle() }
            }
            if showApps {
                CompanionMemoryApps(live: live)
                    .transition(.blurFade.combined(with: .move(edge: .top)).combined(with: .opacity))
            }
        }
    }

    private func parts(_ figures: MemoryFigures) -> [CompositionBar.Part] {
        let total = Double(max(figures.physical, 1))
        return [
            .init(id: "app", fraction: Double(figures.app) / total, color: CompanionTint.memory),
            .init(id: "wired", fraction: Double(figures.wired) / total, color: CompanionTint.wired),
            .init(id: "compressed", fraction: Double(figures.compressed) / total, color: CompanionTint.compressed),
            .init(id: "cached", fraction: Double(figures.cached) / total, color: Palette.cream.opacity(0.32)),
        ]
    }

    private func explanation(_ level: MemoryPressure) -> String {
        switch level {
        case .unknown: "macOS didn't report a level."
        case .normal: "Apps have the memory they need."
        case .warning: "macOS is compressing memory to make room. Quitting apps you aren't using helps."
        case .critical: "Your Mac is short of memory. Save your work and quit apps you aren't using."
        }
    }
}

/// "Free Memory": opens the apps using the most memory. A quiet row with a hover fill.
private struct FreeMemoryToggle: View {
    let showApps: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: Metrics.compact) {
                Image(systemName: "bolt.horizontal.circle")
                    .font(TypeScale.bodyStrong)
                    .foregroundStyle(Palette.accentCyan)
                    .symbolEffect(.bounce, value: reduceMotion ? false : showApps)
                Text("Free Memory").font(TypeScale.rowTitle).foregroundStyle(CompanionInk.primary)
                Text("Quit apps you're not using").font(TypeScale.caption).foregroundStyle(CompanionInk.muted).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(TypeScale.fine.weight(.bold))
                    .foregroundStyle(CompanionInk.secondary)
                    .rotationEffect(.degrees(showApps ? 180 : 0))
            }
            .padding(.horizontal, Metrics.compact)
            .padding(.vertical, Metrics.inset)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Palette.cream.opacity(hovering ? 0.07 : 0)))
            .padding(.horizontal, -8)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .onHover { inside in Motion.perform(reduceMotion, Motion.quick) { hovering = inside } }
        .accessibilityLabel(showApps ? "Hide apps using the most memory" : "Show apps using the most memory")
    }
}

/// What each colour in the bar is, two by two.
private struct Legend: View {
    let figures: MemoryFigures

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: Metrics.gap, verticalSpacing: Metrics.tight) {
            GridRow {
                item("Apps", figures.app, CompanionTint.memory)
                item("Compressed", figures.compressed, CompanionTint.compressed)
            }
            GridRow {
                item("Wired", figures.wired, CompanionTint.wired)
                item("Cached", figures.cached, Palette.cream.opacity(0.4))
            }
        }
        .font(TypeScale.caption)
        .foregroundStyle(CompanionInk.secondary)
        .accessibilityElement(children: .combine)
    }

    private func item(_ title: String, _ bytes: UInt64, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title)
            Spacer(minLength: 4)
            Text(Format.memory(bytes)).monospacedDigit().foregroundStyle(CompanionInk.primary)
                .gatedRollingNumber(Double(bytes), minimumDelta: 256 * 1024 * 1024, relativeThreshold: 0.15)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
    }
}

/// The apps using the most memory, each with Quit (asks politely; never forces).
struct CompanionMemoryApps: View {
    let live: CompanionLiveModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            Text("Quitting an app gives its memory back to macOS. The app can ask to save first; HouseKeeper never force-quits.")
                .font(TypeScale.caption).foregroundStyle(CompanionInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !live.appsLoaded {
                HStack(spacing: Metrics.compact) {
                    CompanionWorkingSymbol(symbol: "memorychip", tint: CompanionTint.memory, size: 20)
                    Text("Measuring apps…").font(TypeScale.caption).foregroundStyle(CompanionInk.muted)
                }
            } else if live.apps.isEmpty {
                Text("No other apps are open.").font(TypeScale.caption).foregroundStyle(CompanionInk.muted)
            } else {
                let largest = live.apps.map(\.footprint).max() ?? 1
                ForEach(Array(live.apps.enumerated()), id: \.element.id) { index, app in
                    MemoryAppRow(live: live, app: app, share: Double(app.footprint) / Double(max(largest, 1)))
                        .staggeredAppear(index)
                        .transition(.asymmetric(insertion: .opacity, removal: .blurFade.combined(with: .move(edge: .trailing))))
                }
            }
            Text("Memory includes each app's helper processes. Free memory isn't wasted: macOS uses it as cache and hands it back on demand.")
                .font(TypeScale.footnote).foregroundStyle(CompanionInk.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(reduceMotion ? nil : Motion.spring, value: live.apps.map(\.pid))
    }
}

/// One app with its share and a two-click Quit. M20: also lists the apps using the most CPU (`value`, `tint`).
struct MemoryAppRow: View {
    let live: CompanionLiveModel
    let app: MemoryApp
    let share: Double
    /// Shown instead of the memory footprint (the CPU list's "28 %"), written by `format`; M25: rolls as it changes.
    var value: Double?
    var format: (Double) -> String = { _ in "" }
    var tint: Color = CompanionTint.memory
    @State private var armed = false
    @State private var hovering = false
    @State private var disarm: Task<Void, Never>?
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let state = live.quitStates[app.pid]
        VStack(alignment: .leading, spacing: Metrics.tight) {
            HStack(spacing: 9) {
                Group {
                    if let icon = live.icon(for: app) {
                        Image(nsImage: icon).resizable().interpolation(.high)
                    } else {
                        Image(systemName: "app.dashed").resizable().foregroundStyle(CompanionInk.muted)
                    }
                }
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: Metrics.inset) {
                        Text(app.name).font(TypeScale.label.weight(.semibold)).foregroundStyle(CompanionInk.primary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Group {
                            if let value {
                                Text(format(value)).monospacedDigit()
                                    .gatedRollingNumber(value)
                            } else {
                                Text(Format.memory(app.footprint)).monospacedDigit()
                                    .gatedRollingNumber(Double(app.footprint), minimumDelta: 128 * 1024 * 1024, relativeThreshold: 0.15)
                            }
                        }
                        .font(TypeScale.note.weight(.medium))
                        .foregroundStyle(CompanionInk.secondary)
                    }
                    Capsule().fill(tint.opacity(0.5))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 3)
                        .scaleEffect(x: max(share, 0.03), anchor: .leading)
                        .animation(reduceMotion ? nil : Motion.chart, value: share)
                        .accessibilityHidden(true)
                }
                quitButton(state)
            }
            if let note = note(state) {
                let text = Text(note.text).font(TypeScale.footnote).foregroundStyle(note.tint)
                    .fixedSize(horizontal: false, vertical: true)
                if state == .asked { text.workingText().transition(.blurFade) } else { text.transition(.blurFade) }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.cream.opacity(hovering ? 0.09 : 0.045))) // tuned
        .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
        .shake(on: Self.quitFailed(state)) // M25: a quit that didn't take nudges the row once
        .animation(reduceMotion ? nil : Motion.snappy, value: state)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(app.name), \(value.map(format) ?? Format.memory(app.footprint))")
    }

    private static func quitFailed(_ state: CompanionLiveModel.QuitState?) -> Bool {
        switch state {
        case .stillOpen?, .refused?: true
        default: false
        }
    }

    @ViewBuilder
    private func quitButton(_ state: CompanionLiveModel.QuitState?) -> some View {
        if state == .asked {
            WorkingSpinner().frame(width: 52).accessibilityElement().accessibilityLabel("Quitting \(app.name)")
        } else {
            Button {
                if armed {
                    disarm?.cancel()
                    armed = false
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    live.quit(app)
                } else {
                    Motion.perform(reduceMotion, Motion.snappy) { armed = true }
                    disarm = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(4))
                        guard !Task.isCancelled else { return }
                        Motion.perform(reduceMotion, Motion.snappy) { armed = false }
                    }
                }
            } label: {
                Text(armed ? "Quit?" : "Quit").frame(minWidth: 30)
            }
            .buttonStyle(CompanionPillButtonStyle(tint: armed ? Palette.accentCyan : Palette.cream, prominent: armed))
            .help(armed ? "Click again to ask \(app.name) to quit." : "Asks \(app.name) to quit, like choosing Quit in its menu.")
            .accessibilityLabel(armed ? "Confirm quit \(app.name)" : "Quit \(app.name)")
        }
    }

    private func note(_ state: CompanionLiveModel.QuitState?) -> (text: String, tint: Color)? {
        switch state {
        case .asked?: ("Asked to quit…", CompanionInk.muted)
        case .stillOpen?: ("Still open. It may be waiting for you to save.", Palette.warning)
        case .refused(let reason)?: (reason, Palette.warning)
        case nil: nil
        }
    }
}
