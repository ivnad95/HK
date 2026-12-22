import HousekeepingCore
import SwiftUI

/// The hero: the startup disk's used-space ring, free space as the big number (one decimal: "52.8 GB"), and Clean
/// (safe junk, in place). Figures come from the shared `DiskSpaceModel`, the same as the sidebar's: it reads every
/// 30 s while this card is on screen, and at once when the Trash changes. Under the figures: what macOS can free on
/// its own, and what waits in the Trash (moving there frees nothing until it's emptied). A change of 50 MB or more
/// shows briefly as "+1.2 GB". While Clean works a gradient runs around the card's rim, only then.
struct CompanionDiskCard: View {
    let space: DiskSpaceModel
    /// Set when the low-space notification is on.
    let alertBelow: Int64?
    let cleaner: CompanionCleaner
    /// M23: set by the Live tab only; lists the apps moving the most bytes under the figures. Nil on the Clean tab.
    var live: CompanionLiveModel? = nil
    @Environment(\.companionOpenCount) private var openCount
    @Environment(\.companionPresented) private var presented
    @Environment(\.reduceMotionEffective) private var reduceMotion

    static let cornerRadius: CGFloat = 22

    var body: some View {
        let disk = space.disk
        let low = disk.map { disk in alertBelow.map { disk.available < $0 } ?? false } ?? false
        let tint = low ? Palette.warning : CompanionTint.disk
        let running = cleaner.clean.isBusy && presented
        CompanionCard(spacing: Metrics.gap, padding: 16, cornerRadius: Self.cornerRadius, glow: tint) {
            HStack(spacing: Metrics.section) {
                ring(disk, tint: tint)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: Metrics.inset) {
                        Text((disk?.name ?? "Startup disk").uppercased())
                            .font(TypeScale.micro)
                            .tracking(0.8)
                            .foregroundStyle(CompanionInk.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        if let blip = space.blip {
                            DiskChangeBadge(blip: blip).transition(reduceMotion ? .opacity : .diskBlip)
                        }
                        if low { CompanionBadge(text: "Low", tint: Palette.warning) }
                    }
                    if let disk {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            RollingDiskBytes(bytes: disk.available, countUp: true)
                                .font(TypeScale.display)
                                .foregroundStyle(low ? Palette.warning : CompanionInk.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .id(openCount)
                            Text("free").font(TypeScale.bodyStrong).foregroundStyle(CompanionInk.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        Text(low ? "Below your \(Format.bytes(alertBelow ?? 0)) alert level"
                                 : "\(DiskSpaceFormat.bytes(disk.used)) used of \(DiskSpaceFormat.bytes(disk.total))")
                            .font(TypeScale.caption)
                            .monospacedDigit()
                            .foregroundStyle(low ? Palette.warning : CompanionInk.muted)
                            .lineLimit(1)
                    } else {
                        Text("Reading…").font(TypeScale.cardStat)
                            .foregroundStyle(CompanionInk.muted)
                            .workingText()
                    }
                }
            }
            notes
            CompanionDivider()
            CompanionCleanPanel(cleaner: cleaner)
            if let live {
                CompanionResourceApps(title: "Using the disk most", live: live, apps: live.diskApps,
                                      tint: CompanionTint.disk, format: Format.rate)
            }
        }
        .overlay {
            if running {
                CleanRunningRim(cornerRadius: Self.cornerRadius).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: running)
        .animation(reduceMotion ? nil : Motion.snappy, value: space.blip)
        .onChange(of: presented, initial: true) { _, isPresented in space.setVisible(isPresented, consumer: "menu-bar") }
        .onDisappear { space.setVisible(false, consumer: "menu-bar") }
    }

    /// What macOS can free by itself, and what waits in the Trash (the Clean result just below says the Trash itself).
    @ViewBuilder private var notes: some View {
        let purgeable = space.purgeableNote
        let trash = showsCleanResult ? nil : space.trashNote
        if purgeable != nil || trash != nil {
            VStack(alignment: .leading, spacing: 5) {
                if let purgeable {
                    DiskNote(symbol: "arrow.triangle.2.circlepath", text: purgeable, tint: CompanionInk.muted)
                        .help("Finder counts this space as available: macOS frees it (local snapshots, caches it manages) as soon as something needs it.")
                }
                if let trash {
                    let locked = space.trash?.state == .needsFullDiskAccess
                    DiskNote(symbol: locked ? "lock" : "trash", text: trash,
                             tint: locked ? Palette.warning : CompanionInk.secondary)
                        .help(locked ? "macOS protects the \(TrashWording.name). Allow Full Disk Access in System Settings to measure it."
                                     : "Moving to the \(TrashWording.name) frees nothing until the \(TrashWording.name) is emptied.")
                }
            }
            .transition(.opacity)
        }
    }

    private var showsCleanResult: Bool {
        if case .cleaned = cleaner.phase { return true }
        return false
    }

    private func ring(_ disk: DiskStatus?, tint: Color) -> some View {
        // One shared rule for the number, the ring and VoiceOver: 100% only for a disk that is really full, and an
        // unknown reading is unknown rather than 0% (a disk with gigabytes free used to read "100% used").
        let percent = DiskSpaceFormat.usedPercent(disk)
        let scanning = cleaner.phase == .scanning
        return ZStack {
            UsageRing(fraction: DiskSpaceFormat.usedRingFraction(disk), tint: tint, lineWidth: 8, busy: scanning)
                .id(openCount)
            VStack(spacing: -1) {
                Group {
                    if let percent {
                        Text("\(percent)%").rollingNumber(Double(percent))
                    } else {
                        Text("–")
                    }
                }
                .font(TypeScale.panelStat)
                .monospacedDigit()
                .foregroundStyle(CompanionInk.primary)
                Text("used").font(TypeScale.fine.weight(.medium)).foregroundStyle(CompanionInk.muted)
            }
            .opacity(scanning ? 0.35 : 1)
        }
        .frame(width: 78, height: 78)
        .accessibilityElement()
        .accessibilityLabel("Disk used")
        .accessibilityValue(percent.map { "\($0) percent" } ?? "not measured")
    }
}

/// One explanatory line under the hero figures.
private struct DiskNote: View {
    let symbol: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.inset) {
            Image(systemName: symbol)
                .font(TypeScale.glyph)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(TypeScale.caption)
        .monospacedDigit()
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A soft cyan-and-teal gradient running around the hero card's rim, only while Clean works and the window is on
/// screen (it's removed otherwise, so nothing loops while idle). Static under Reduce Motion.
private struct CleanRunningRim: View {
    let cornerRadius: CGFloat
    @State private var angle = 0.0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let gradient = AngularGradient(colors: [Palette.accentCyan, Palette.accentCyan.opacity(0.08), CompanionTint.disk.opacity(0.9),
                                                Palette.accentCyan.opacity(0.08), Palette.accentCyan],
                                       center: .center, angle: .degrees(angle))
        shape.strokeBorder(gradient, lineWidth: 1.5)
            .shadow(color: Palette.accentCyan.opacity(0.35), radius: 6)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(Motion.orbit) { angle = 360 }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// M23: "Using the disk most" / "Using the most energy": the CPU list's rows (icon, bar scaled to the largest, Quit)
/// with a formatted rate. Nothing at all until the first reading, so the card keeps its height while measuring.
struct CompanionResourceApps: View {
    let title: String
    let live: CompanionLiveModel
    let apps: [CompanionLiveModel.ResourceApp]
    let tint: Color
    let format: (Double) -> String
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Group {
            if !apps.isEmpty {
                CompanionDivider()
                Text(title).font(TypeScale.caption.weight(.semibold)).foregroundStyle(CompanionInk.secondary)
                let peak = apps.map(\.value).max() ?? 1
                ForEach(apps) { app in
                    MemoryAppRow(live: live, app: app.memoryApp, share: app.value / max(peak, 1), value: app.value, format: format,
                                 tint: tint)
                }
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: apps)
    }
}
