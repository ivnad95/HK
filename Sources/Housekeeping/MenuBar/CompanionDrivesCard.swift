import HousekeepingCore
import SwiftUI

/// The startup disk on the Drives tab (M25): name, free of total and a thin used bar, so every drive is in one place.
/// The Clean tab's hero keeps the ring and the Clean button.
struct CompanionStartupDiskCard: View {
    let space: DiskSpaceModel

    var body: some View {
        let disk = space.disk
        // The shared rule: 100% only for a disk that is really full, and an unknown reading is unknown rather
        // than 0% (this card used to round a disk with free space up to "100 % used").
        let used = DiskSpaceFormat.usedPercent(disk)
        CompanionCard {
            CompanionCardHeader(symbol: "internaldrive", tint: CompanionTint.disk, title: disk?.name ?? "Startup disk",
                                subtitle: disk.map { "\(DiskSpaceFormat.bytes($0.available)) free of \(DiskSpaceFormat.bytes($0.total))" }
                                    ?? "Reading…",
                                working: disk == nil) {
                if disk != nil {
                    CompanionBadge(text: "\(DiskSpaceFormat.usedPercentText(disk)) used", tint: CompanionInk.secondary)
                }
            }
            if let disk {
                CompositionBar(parts: [.init(id: "used", fraction: DiskSpaceFormat.usedRingFraction(disk),
                                              color: CompanionTint.disk)])
                    .accessibilityLabel(used.map { "\($0) percent used" } ?? "used share not measured")
            }
        }
    }
}

/// Connected external drives, each with Eject (on click only).
struct CompanionDrivesCard: View {
    let companion: CompanionModel
    let drives: [ExternalDrive]?

    var body: some View {
        CompanionCard {
            HStack(spacing: Metrics.control) {
                IconTile(symbol: "externaldrive", accent: CompanionTint.drives, size: 28)
                Text("External drives").font(TypeScale.bodyStrong).foregroundStyle(CompanionInk.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let drives, !drives.isEmpty {
                    Text("\(drives.count)")
                        .font(TypeScale.captionStrong)
                        .monospacedDigit()
                        .foregroundStyle(CompanionInk.secondary)
                        .padding(.horizontal, Metrics.compact)
                        .padding(.vertical, Metrics.pair)
                        .background(Capsule().fill(Palette.cream.opacity(0.08)))
                        .rollingNumber(Double(drives.count))
                        .accessibilityLabel("\(drives.count) connected")
                }
            }
            if let drives, !drives.isEmpty {
                VStack(spacing: Metrics.inset) {
                    ForEach(drives) { drive in
                        DriveRow(companion: companion, drive: drive)
                            .transition(.blurFade)
                    }
                }
            } else {
                Text(drives == nil ? "Looking for drives…" : "No external drives connected.")
                    .font(TypeScale.caption)
                    .foregroundStyle(CompanionInk.muted)
                    .workingText(drives == nil) // until the first status reading
            }
        }
    }
}

private struct DriveRow: View {
    let companion: CompanionModel
    let drive: ExternalDrive
    @State private var hovering = false
    @State private var bounces = 0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let ejecting = companion.ejecting.contains(drive.id)
        VStack(alignment: .leading, spacing: Metrics.inset) {
            HStack(spacing: Metrics.control) {
                IconTile(symbol: "externaldrive.fill", accent: CompanionTint.drives, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(drive.name).font(TypeScale.rowTitle).foregroundStyle(CompanionInk.primary)
                        .lineLimit(1).truncationMode(.middle)
                    Text(subtitle).font(TypeScale.caption).monospacedDigit().foregroundStyle(CompanionInk.muted).lineLimit(1)
                    if drive.volumes.count > 1 {
                        Text(drive.volumes.map(\.name).joined(separator: ", "))
                            .font(TypeScale.footnote).foregroundStyle(CompanionInk.muted).lineLimit(1).truncationMode(.tail)
                    }
                }
                Spacer(minLength: 6)
                Button {
                    bounces += 1
                    companion.eject(drive)
                } label: {
                    HStack(spacing: 5) {
                        // M25 review: the button's own symbol pulses while the drive ejects (no spinner, no sweep).
                        Image(systemName: "eject.fill")
                            .symbolEffect(.bounce, value: reduceMotion ? 0 : bounces)
                            .symbolEffect(.pulse, isActive: ejecting && !reduceMotion)
                            .symbolEffectsRemoved(reduceMotion)
                            .accessibilityHidden(true)
                        Text(ejecting ? "Ejecting…" : "Eject")
                    }
                }
                // Our own pill: a disabled system button would take its dimmed colour from the system appearance.
                .buttonStyle(CompanionPillButtonStyle())
                .disabled(ejecting)
#if HOUSEKEEPER_DEV
                .disabled(companion.isDevelopmentRoot)
#endif
                .help(help)
                .accessibilityLabel("Eject \(drive.name)")
                .accessibilityValue(ejecting ? "ejecting" : "")
                .accessibilityHint(drive.volumes.count > 1 ? "Ejects all \(drive.volumes.count) volumes on this drive" : "")
            }
            if let error = companion.ejectErrors[drive.id] {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .shake(on: companion.ejectFailures[drive.id] ?? 0) // M25: one nudge per new failure, none when a retry clears the old one
        .padding(.horizontal, Metrics.control)
        .padding(.vertical, Metrics.compact)
        .background(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
            .fill(Palette.cream.opacity(hovering ? 0.085 : 0.045)))
        .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(drive.name)
    }

    private var subtitle: String {
        let free = drive.total > 0 ? "\(Format.bytes(drive.available)) free of \(Format.bytes(drive.total))" : ""
        if drive.volumes.count > 1 { return "\(drive.volumes.count) volumes · " + free }
        return free
    }

    private var help: String {
#if HOUSEKEEPER_DEV
        if companion.isDevelopmentRoot { return "A fixture drive (development root): Eject is turned off." }
#endif
        return drive.volumes.count > 1
            ? "Eject \(drive.name): unmounts all \(drive.volumes.count) volumes, then ejects the drive."
            : "Eject \(drive.name)"
    }
}
