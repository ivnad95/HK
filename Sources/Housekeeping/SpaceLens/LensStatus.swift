import HousekeepingCore
import SwiftUI

/// A note about the scan, for the map's header: the first is the header's one chip, the others join its subtitle.
/// In order of importance.
enum LensStatus: Equatable {
    case disconnected
    /// Folders at or below the current one weren't read (because the scan was stopped, or they couldn't be).
    case unreadable(count: Int, stopped: Bool)
    case stopped
    case stale
    case dataVolume(excluded: [String])
    case cloudOnly(count: Int)

    static func all(_ tree: SpaceTree, _ node: SpaceNode, isStale: Bool = false, isVolumeDisconnected: Bool = false) -> [LensStatus] {
        let stats = tree.stats
        var notes: [LensStatus] = []
        if isVolumeDisconnected { notes.append(.disconnected) }
        if node.incompleteCount > 0 {
            notes.append(.unreadable(count: Int(node.incompleteCount), stopped: stats.wasStopped))
        } else if stats.wasStopped {
            notes.append(.stopped)
        }
        if isStale && !isVolumeDisconnected { notes.append(.stale) }
        if !stats.excludedPaths.isEmpty { notes.append(.dataVolume(excluded: stats.excludedPaths)) }
        if stats.datalessSkipped > 0 { notes.append(.cloudOnly(count: stats.datalessSkipped)) }
        return notes
    }

    /// As a chip.
    var title: String {
        switch self {
        case .disconnected: return "Volume disconnected"
        case .unreadable(let count, let stopped):
            let noun = count == 1 ? "folder" : "folders"
            return stopped ? "Partial scan · \(count.formatted()) \(noun) not read" : "Couldn't read \(count.formatted()) \(noun)"
        case .stopped: return "Partial: scan was stopped"
        case .stale: return "Scan may be outdated"
        case .dataVolume: return "Data volume counted once"
        case .cloudOnly(let count): return "\(count.formatted()) iCloud-only items skipped"
        }
    }

    /// Inside the subtitle.
    var text: String {
        switch self {
        case .dataVolume: "data volume counted once"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .disconnected: "externaldrive.badge.xmark"
        case .unreadable: "lock"
        case .stopped: "pause.circle"
        case .stale: "arrow.clockwise"
        case .dataVolume: "link"
        case .cloudOnly: "icloud"
        }
    }

    var isWarning: Bool {
        switch self {
        case .disconnected, .unreadable, .stopped, .stale: true
        case .dataVolume, .cloudOnly: false
        }
    }

    var help: String? {
        switch self {
        case .disconnected:
            "The scanned volume was unmounted. Volume figures are unavailable until you reconnect and scan again."
        case .stale:
            "Files or free disk space changed since this scan started. Scan again for current figures."
        case .dataVolume(let excluded):
            "Folders such as /Users and /Applications live on the data volume. They're counted once, under their usual names; \(excluded.joined(separator: ", ")) isn't walked a second time."
        case .cloudOnly:
            "Files stored only in iCloud take no space on this Mac and aren't downloaded by scanning."
        default: nil
        }
    }
}

/// The header's one chip. "Couldn't read N folders" opens the list of those folders.
struct LensStatusChip: View {
    let status: LensStatus
    let model: SpaceLensModel
    let tree: SpaceTree
    @State private var showUnreadable = false

    var body: some View {
        let chip = Chip(text: status.title, symbol: status.symbol, tint: status.isWarning ? Palette.warning : Palette.secondary)
        if case .unreadable = status {
            Button { showUnreadable = true } label: { chip }
                .buttonStyle(.plain)
                .accessibilityHint("Lists the folders")
                .popover(isPresented: $showUnreadable) {
                    UnreadableList(model: model, stats: tree.stats, within: tree.url(of: model.current))
                }
        } else {
            chip.help(status.help ?? "")
        }
    }
}

private struct UnreadableList: View {
    let model: SpaceLensModel
    let stats: SpaceScanStats
    let within: URL

    var body: some View {
        let folder = PathUtils.realPath(within.path) ?? within.path
        let samples = stats.unreadableSamples.filter { PathUtils.isInside($0, folder) }
        VStack(alignment: .leading, spacing: Metrics.compact) {
            HStack(spacing: Metrics.control) {
                IconTile(symbol: "lock", accent: Palette.warning, size: 28)
                Text(stats.wasStopped ? "Folders Space Lens didn't read" : "Folders Space Lens couldn't read")
                    .font(TypeScale.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(stats.wasStopped
                 ? "The scan was stopped before reaching some folders. Their sizes aren't included, and folders containing them can't be selected as a whole."
                 : "Their sizes aren't included, and folders containing them can't be selected as a whole.")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.tight) {
                    ForEach(samples, id: \.self) { path in
                        Text(Format.path(path, roots: model.roots))
                            .font(TypeScale.caption.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if stats.unreadable > stats.unreadableSamples.count {
                        Text("Only the first \(stats.unreadableSamples.count) of \(stats.unreadable.formatted()) are listed.")
                            .font(TypeScale.caption)
                            .foregroundStyle(Palette.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Metrics.control)
            }
            .frame(maxHeight: 220)
            .background(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous).fill(Palette.cream.opacity(0.06)))
        }
        .padding(Metrics.section)
        .frame(width: 420)
    }
}

/// Disk usage of the scanned volume: free space on the label row, then this scan and other used space (the list
/// panel's footer). When the volume is the startup disk, the figures are the shared live reading (M14D: Finder's
/// figure, refreshed every 30 s while this shows and when the Trash changes), with the Trash and the brief "+1.2 GB";
/// other volumes keep the figure taken when the scan finished.
struct VolumeUsageBar: View {
    let usage: VolumeUsage
    let scanned: Int64
    let scannedName: String
    @Environment(AppModel.self) private var model
    @State private var shown = false
    /// The scanned folder is on the disk `model.diskSpace` reads.
    @State private var isLive = false
    @State private var showBreakdown = false
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let space = model.diskSpace
        let lens = model.spaceLens
        let live = isLive ? space.disk : nil
        let coverage = lens?.coverage(diskStatus: live)
        let disconnected = coverage?.isVolumeDisconnected == true
        let totalBytes = disconnected ? nil : (coverage?.totalBytes ?? usage.total)
        let available = disconnected ? nil : (coverage?.availableBytes ?? usage.available)
        let usedBytes = totalBytes.flatMap { total in available.map { max(0, total - $0) } } ?? 0
        let total = Double(max(totalBytes ?? 1, 1))
        let scannedPart = disconnected ? 0 : min(Double(scanned), Double(usedBytes))
        let otherPart = disconnected ? 0 : max(0, Double(usedBytes) - scannedPart)
        let grown = shown || reduceMotion
        let highContrast = contrast == .increased
        let trashNote = (isLive && !disconnected) ? space.trashNote : nil
        let purgeableText = disconnected ? nil : (coverage?.purgeableBytes.flatMap { $0 > DiskSpaceFormat.purgeableNoteMinimum ? DiskSpaceFormat.bytes($0) : nil })

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: Metrics.compact) {
                IconTile(symbol: disconnected ? "externaldrive.badge.xmark" : "internaldrive",
                         accent: disconnected ? Palette.warning : IconTile.neutral, size: 22)
                SectionCaption(usage.name)
                Spacer(minLength: 4)
                if isLive, !disconnected, let blip = space.blip {
                    DiskChangeBadge(blip: blip).transition(reduceMotion ? .opacity : .diskBlip)
                }
                if let available {
                    RollingDiskBytes(bytes: available, suffix: " free")
                        .font(TypeScale.caption.weight(.medium))
                        .foregroundStyle(highContrast ? Palette.cream : Palette.secondary)
                } else {
                    Text(SpaceCoverage.unavailableText)
                        .font(TypeScale.caption.weight(.medium))
                        .foregroundStyle(Palette.warning)
                }
                Button {
                    showBreakdown = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(TypeScale.caption)
                        .foregroundStyle(highContrast ? Palette.cream : Palette.secondary)
                        .frame(minWidth: 24, minHeight: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Storage and scope breakdown")
                .accessibilityHint("Shows measured files, inaccessible paths, and volume accounting")
                .help("Storage & Scope Breakdown")
                .popover(isPresented: $showBreakdown) {
                    if let coverage, let lens {
                        StorageBreakdownView(coverage: coverage, roots: lens.roots)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                GeometryReader { proxy in
                    HStack(spacing: Metrics.pair) {
                        if !disconnected {
                            Capsule()
                                .fill(barFill(highContrast: highContrast))
                                .shadow(color: (reduceTransparency || highContrast) ? .clear : LensColors.accent.opacity(0.5), radius: 4)
                                .frame(width: grown ? max(4, proxy.size.width * scannedPart / total) : 4)
                            Capsule()
                                .fill(Palette.cream.opacity(highContrast ? 0.55 : reduceTransparency ? 0.42 : 0.32))
                                .frame(width: grown ? max(0, proxy.size.width * otherPart / total) : 0)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(Metrics.pair)
                    .background {
                        Capsule().fill(Palette.cream.opacity(reduceTransparency ? 0.16 : 0.08))
                            .overlay {
                                if highContrast {
                                    Capsule().strokeBorder(Palette.cream.opacity(0.55), lineWidth: 1)
                                }
                            }
                    }
                }
                .frame(height: 10)

                HStack(spacing: Metrics.control) {
                    legend(LensColors.accent, "\(scannedName) \(Format.bytes(scanned))", highContrast: highContrast)
                    if disconnected {
                        legend(Palette.warning, "Volume disconnected", highContrast: highContrast)
                    } else {
                        let outside = coverage?.outsideScopeBytes ?? Int64(otherPart)
                        legend(Palette.cream.opacity(highContrast ? 0.55 : 0.35), "Outside scope \(Format.bytes(outside))", highContrast: highContrast)
                    }
                }
                .font(TypeScale.micro.weight(.regular))
                .foregroundStyle(highContrast ? Palette.secondary : Palette.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .monospacedDigit()

                if let purgeableText {
                    Text("Available includes \(purgeableText) macOS can purge automatically")
                        .font(TypeScale.footnote)
                        .foregroundStyle(highContrast ? Palette.secondary : Palette.tertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let trashNote {
                    Label(trashNote, systemImage: space.trash?.state == .needsFullDiskAccess ? "lock" : "trash")
                        .font(TypeScale.micro.weight(.regular))
                        .foregroundStyle(space.trash?.state == .needsFullDiskAccess ? Palette.warning : Palette.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Disk usage of \(usage.name)")
            .accessibilityValue(accessibilitySummary(available: available, totalBytes: totalBytes, outside: Int64(otherPart), disconnected: disconnected, purgeableText: purgeableText, trashNote: trashNote))
        }
        .accessibilityElement(children: .contain)
        .animation(reduceMotion ? nil : Motion.spring, value: scanned)
        .animation(reduceMotion ? nil : Motion.spring, value: usedBytes)
        .animation(reduceMotion ? nil : Motion.snappy, value: space.blip)
        .onAppear { Motion.perform(reduceMotion, Motion.spring.delay(0.15)) { shown = true } }
        .task(id: model.spaceLens?.scannedTarget?.url) {
            guard let url = model.spaceLens?.scannedTarget?.url else { return }
            isLive = await space.readsDisk(of: url)
        }
        .onChange(of: space.disk) { _, disk in
            if isLive { model.spaceLens?.noteLiveDisk(disk) }
        }
        .onChange(of: isLive) { _, nowLive in
            if nowLive { model.spaceLens?.noteLiveDisk(space.disk) }
        }
        .background {
            if isLive { Color.clear.reportsDiskSpaceVisibility(space, as: "space-lens") }
        }
        .help(help(live, disconnected: disconnected))
    }

    private func barFill(highContrast: Bool) -> AnyShapeStyle {
        if reduceTransparency || highContrast {
            return AnyShapeStyle(LensColors.accent)
        }
        return AnyShapeStyle(LinearGradient(colors: [LensColors.accent.opacity(0.75), LensColors.accent],
                                            startPoint: .leading, endPoint: .trailing))
    }

    private func accessibilitySummary(available: Int64?, totalBytes: Int64?, outside: Int64, disconnected: Bool, purgeableText: String?, trashNote: String?) -> String {
        if disconnected {
            return "\(scannedName) \(Format.bytes(scanned)), volume disconnected, capacity \(SpaceCoverage.unavailableText)"
        }
        guard let available, let totalBytes else {
            return "\(scannedName) \(Format.bytes(scanned)), volume capacity \(SpaceCoverage.unavailableText)"
        }
        var parts = [
            "\(scannedName) \(Format.bytes(scanned))",
            "outside scope \(Format.bytes(outside))",
            "\(DiskSpaceFormat.free(available)) \(DiskSpaceFormat.total(totalBytes))"
        ]
        if let purgeableText { parts.append("includes \(purgeableText) purgeable") }
        if let trashNote { parts.append(trashNote) }
        return parts.joined(separator: ", ")
    }

    private func help(_ live: DiskStatus?, disconnected: Bool) -> String {
        if disconnected {
            return "The scanned volume was disconnected. Reconnect it and run a new scan for live capacity."
        }
        let other = "“Outside scope” is everything outside this scan: other folders, system or other APFS volumes, and snapshots."
        guard live != nil else { return other }
        let purgeable = DiskSpaceFormat.purgeableNote(live).map { " Free space " + $0.prefix(1).lowercased() + $0.dropFirst() + "." } ?? ""
        return other + purgeable + " Moving to the \(TrashWording.name) frees space only once the \(TrashWording.name) is emptied."
    }

    private func legend(_ color: Color, _ text: String, highContrast: Bool) -> some View {
        HStack(spacing: Metrics.tight) {
            Circle().fill(color)
                .overlay {
                    if highContrast { Circle().strokeBorder(Palette.cream.opacity(0.6), lineWidth: 0.75) }
                }
                .frame(width: 6, height: 6)
            Text(text)
        }
    }
}

/// Header trigger for the read-only Storage & Scope Breakdown popover.
struct StorageBreakdownButton: View {
    let model: SpaceLensModel
    let tree: SpaceTree
    @Environment(AppModel.self) private var app
    @State private var isPresented = false
    @State private var isLive = false

    var body: some View {
        let live = isLive ? app.diskSpace.disk : nil
        let coverage = SpaceCoverage(
            tree: tree,
            target: model.scannedTarget,
            usage: model.usage,
            diskStatus: live,
            isStale: model.isStale,
            isVolumeDisconnected: model.isVolumeDisconnected
        )
        Button {
            isPresented = true
        } label: {
            Label("Breakdown", systemImage: "chart.bar.doc.horizontal")
        }
        .buttonStyle(SecondaryButtonStyle())
        .help("View read-only storage and scan scope breakdown")
        .accessibilityLabel("Storage and scope breakdown")
        .task(id: model.scannedTarget?.url) {
            guard let url = model.scannedTarget?.url else { isLive = false; return }
            isLive = await app.diskSpace.readsDisk(of: url)
        }
        .popover(isPresented: $isPresented) {
            StorageBreakdownView(coverage: coverage, roots: model.roots)
        }
    }
}

/// Read-only Storage & Scope Breakdown popover explaining measured files, exclusions, and volume accounting.
struct StorageBreakdownView: View {
    let coverage: SpaceCoverage
    let roots: Roots
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let highContrast = contrast == .increased
        let cardFill = Palette.cream.opacity(reduceTransparency ? 0.14 : 0.06)
        let strokeColor = Palette.cream.opacity(highContrast ? 0.35 : 0.10)

        VStack(alignment: .leading, spacing: Metrics.inner) {
            HStack(spacing: Metrics.control) {
                IconTile(symbol: coverage.isVolumeDisconnected ? "externaldrive.badge.xmark" : "chart.bar.doc.horizontal",
                         accent: coverage.isComplete ? LensColors.accent : Palette.warning, size: 28)
                VStack(alignment: .leading, spacing: Metrics.pair) {
                    Text("Storage & Scope Breakdown")
                        .font(TypeScale.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(coverage.targetName) · \(Format.path(coverage.targetPath, roots: roots))")
                        .font(TypeScale.caption.monospaced())
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            sectionCard(fill: cardFill, stroke: strokeColor) {
                SectionCaption("Scope & coverage")
                row("Scope", coverage.scopeLabel)
                row("Status", coverage.statusTitle, valueColor: coverage.isComplete ? Palette.mint : Palette.warning)
                Text(coverage.statusDetail)
                    .font(TypeScale.footnote)
                    .foregroundStyle(highContrast ? Palette.secondary : Palette.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            sectionCard(fill: cardFill, stroke: strokeColor) {
                SectionCaption("This scan (read-only)")
                row("Measured files", Format.bytes(coverage.measuredBytes))
                row("Items counted", "\(coverage.measuredFiles.formatted()) files · \(coverage.measuredDirectories.formatted()) folders")
                if coverage.hardLinkDuplicatesSkipped > 0 {
                    row("Hard-link duplicates", "\(coverage.hardLinkDuplicatesSkipped.formatted()) skipped (counted once)")
                }
                row("Inaccessible folders", inaccessibleText,
                    valueColor: (coverage.unreadableFolders > 0 || coverage.isRootPermissionDenied) ? Palette.warning : Palette.secondary)
                row("iCloud-only skipped", "\(coverage.datalessSkipped.formatted()) placeholders")
                row("Exclusions", exclusionsText)
            }

            sectionCard(fill: cardFill, stroke: strokeColor) {
                SectionCaption("Volume accounting")
                if coverage.hasVolumeAccounting, !coverage.isVolumeDisconnected {
                    row("Volume", coverage.volumeName ?? SpaceCoverage.unavailableText)
                    row("Total capacity", formatOptionalBytes(coverage.totalBytes))
                    row("Outside scanned scope", formatOptionalBytes(coverage.outsideScopeBytes))
                    Text("Other folders, system or other APFS volumes, and snapshots outside this scan (not reclaimable from here).")
                        .font(TypeScale.footnote)
                        .foregroundStyle(highContrast ? Palette.secondary : Palette.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    row("Available (Finder)", formatOptionalBytes(coverage.availableBytes))
                    row("Plain free space", formatOptionalBytes(coverage.plainFreeBytes))
                    row("Purgeable space", formatOptionalBytes(coverage.purgeableBytes))
                    Text("Finder available already includes purgeable space; never added twice.")
                        .font(TypeScale.footnote)
                        .foregroundStyle(highContrast ? Palette.secondary : Palette.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    row("Capacity & free space", SpaceCoverage.unavailableText, valueColor: Palette.warning)
                    Text(coverage.isVolumeDisconnected
                         ? "The volume was disconnected, so live capacity cannot be read."
                         : "Volume capacity figures were unavailable for this location.")
                        .font(TypeScale.footnote)
                        .foregroundStyle(highContrast ? Palette.secondary : Palette.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(Metrics.section)
        .frame(width: 400)
    }

    private var inaccessibleText: String {
        if coverage.isRootPermissionDenied { return "Root access denied" }
        if coverage.privacyDeniedFolders > 0 {
            return "\(coverage.unreadableFolders.formatted()) (\(coverage.privacyDeniedFolders.formatted()) privacy-protected)"
        }
        return "\(coverage.unreadableFolders.formatted())"
    }

    private var exclusionsText: String {
        var parts: [String] = []
        if !coverage.excludedPaths.isEmpty {
            let paths = coverage.excludedPaths.map { Format.path($0, roots: roots) }.joined(separator: ", ")
            parts.append("Firmlinked: \(paths)")
        }
        if coverage.otherVolumesSkipped > 0 {
            parts.append("\(coverage.otherVolumesSkipped.formatted()) other \(coverage.otherVolumesSkipped == 1 ? "volume" : "volumes") skipped")
        }
        return parts.isEmpty ? "None" : parts.joined(separator: " · ")
    }

    private func formatOptionalBytes(_ value: Int64?) -> String {
        value.map { Format.bytes($0) } ?? SpaceCoverage.unavailableText
    }

    private func sectionCard<Content: View>(fill: Color, stroke: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Metrics.inner)
        .background(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous).strokeBorder(stroke, lineWidth: 0.75))
    }

    private func row(_ label: String, _ value: String, valueColor: Color = Palette.cream) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.compact) {
            Text(label)
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(TypeScale.caption.weight(.medium))
                .foregroundStyle(valueColor)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
