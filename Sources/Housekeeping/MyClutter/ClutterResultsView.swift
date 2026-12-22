import HousekeepingCore
import SwiftUI

/// The hero total in the page header, then one stat tile per lens: Large & Old, Duplicates, Similar Images,
/// Downloads. Cards scroll under the header.
struct ClutterResultsView: View {
    let model: ClutterModel
    let flow: ModuleFlow

    /// Everything listed, each file once (a file can be both large and a duplicate).
    static func lookThroughTotal(_ result: ModuleResult) -> Int64 {
        ClutterReviewView.uniqueSize(result.allItems)
    }

    var body: some View {
        if let result = flow.result, let report = model.report {
            content(result, report)
        }
    }

    @ViewBuilder private func content(_ result: ModuleResult, _ report: ClutterReport) -> some View {
        let needsAccess = result.categories.contains { $0.needsPermission == .fullDiskAccess }
        Group {
            if result.allItems.isEmpty && !needsAccess {
                ClutterEmptyState(symbol: "checkmark.seal", tint: Palette.mint, title: "Nothing to tidy", count: "0 items",
                                  message: "No big, duplicate or similar files turned up in \(model.targetDisplay). "
                                      + "Try another folder with Change Folder below.",
                                  large: true)
            } else {
                ScrollView {
                    VStack(spacing: Metrics.gap) {
                        if needsAccess { PermissionBanner() }
                        let lenses = ClutterCatalog.lenses
                        let scores = lenses.map { lens in
                            let keepers: Set<String>
                            switch lens.id {
                            case ClutterCatalog.duplicates.id: keepers = Set(report.sets.filter { $0.kind == .duplicates }.map(\.keeper))
                            case ClutterCatalog.similar.id: keepers = Set(report.sets.filter { $0.kind == .similarImages }.map(\.keeper))
                            default: keepers = []
                            }
                            return ClutterReviewView.uniqueSize(flow.items(in: lens).filter { $0.canTrash && !keepers.contains($0.id) })
                        }
                        let lead = scores.max().flatMap { $0 > 0 ? scores.firstIndex(of: $0) : nil }
                        if let lead {
                            LensCard(flow: flow, lens: lenses[lead], summary: LensSummary(lenses[lead], report: report, flow: flow))
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Metrics.gap)], spacing: Metrics.gap) {
                            ForEach(lenses.indices, id: \.self) { index in
                                if index != lead {
                                    LensCard(flow: flow, lens: lenses[index], summary: LensSummary(lenses[index], report: report, flow: flow))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.page)
                    .padding(.top, Metrics.header) // the header's fade ends here
                    .padding(.bottom, Metrics.section)
                }
#if HOUSEKEEPER_DEV
                .defaultScrollAnchor(Autopilot.scrollToEnd ? .bottom : .top)
#else
                .defaultScrollAnchor(.top)
#endif
            }
        }
        .pageHeader { header(result) }
        .pageFooter { footer(report) }
    }

    private func header(_ result: ModuleResult) -> some View {
        let selected = flow.selectedItems
        let style = ModuleStyle.of(.myClutter)
        let subtitle = result.allItems.isEmpty ? "In \(model.targetDisplay)"
            : "In \(model.targetDisplay) · \(Format.bytes(flow.selectedSize)) selected"
        return PageHeader(subtitle: subtitle, accent: style.accent, eyebrow: (style.symbol, style.title)) {
            if result.allItems.isEmpty {
                Text("Nothing to look through").font(TypeScale.display)
            } else {
                CountingBytes(bytes: Self.lookThroughTotal(result), suffix: " to look through").font(TypeScale.display)
            }
        } actions: {
            // With nothing listed both would be disabled: the empty state below says so instead.
            if !result.allItems.isEmpty {
                Button("Review All") { flow.review() }
                    .buttonStyle(SecondaryButtonStyle())
                Button(flow.readiness.heldCount == 0 ? "Move \(Format.bytes(flow.selectedSize)) to \(TrashWording.name)"
                                                      : "Move Selected to \(TrashWording.name)") { flow.requestTrash(selected) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(selected.isEmpty)
            }
        }
    }

    private func footer(_ report: ClutterReport) -> some View {
        let stats = report.stats
        let seconds = report.result.finishedAt.timeIntervalSince(report.result.startedAt)
        let duration = seconds < 0.1 ? "under 0.1 s" : "\(seconds.formatted(.number.precision(.fractionLength(1)))) s"
        let usedSpotlight = if case .used = stats.spotlight { true } else { false }
        return HStack(spacing: Metrics.section) {
            Text("Scanned \(stats.filesSeen.formatted()) files in \(duration)"
                 + (stats.unreadable > 0 ? " · \(stats.unreadable.formatted()) couldn't be read" : "")
                 + " · nothing changes until you confirm")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.tertiary)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
                .help(usedSpotlight ? "Scanned with Spotlight and a full scan." : "Scanned in full (Spotlight had nothing here).")
            Spacer()
            ReplaceScanButton(title: "Change Folder", symbol: "folder",
                              needsConfirmation: !(flow.result?.allItems.isEmpty ?? true)) { flow.startOver() }
                .buttonStyle(LinkButtonStyle()).font(TypeScale.caption.weight(.medium))
            ReplaceScanButton(title: "Scan Again", symbol: "arrow.clockwise",
                              needsConfirmation: !(flow.result?.allItems.isEmpty ?? true)) { flow.startScan() }
                .buttonStyle(LinkButtonStyle()).font(TypeScale.caption.weight(.medium))
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, Metrics.control)
    }
}

/// What a lens card shows: the total, one detail line, at most one chip, and what's preselected.
struct LensSummary {
    var bytes: Int64 = 0
    /// M24b: a lens that frees nothing (Empty Folders & Files) shows its count instead of 0 bytes.
    var count: Int?
    var line = ""
    var chip: (text: String, symbol: String)?
    var preselected: [ScanItem] = []
    /// A few pictures to preview on the card (Similar Images only).
    var peek: [String] = []
    var isEmpty = true
    var needsAccess = false

    @MainActor
    init(_ lens: CategoryGroup, report: ClutterReport, flow: ModuleFlow) {
        // The current result, so what Ignore dropped is gone from the cards too (M22 D21).
        let categories = (flow.result ?? report.result).categories(in: lens)
        let items = flow.result == nil ? categories.flatMap(\.items) : flow.items(in: lens) // cached (M26 P19)
        let total = items.reduce(Int64(0)) { $0 + $1.allocatedSize }
        needsAccess = categories.contains { $0.needsPermission != nil }
        isEmpty = items.isEmpty
        preselected = items.filter { flow.isSelected($0) } // every lens offers Move for what's ticked (M22 D6)
        switch lens.id {
        case ClutterCatalog.large.id:
            let stale = items.filter { AccessAge.halfYear.matches(report.facets[$0.id]?.lastAccess) }.count
            bytes = total
            line = "\(Format.items(items.count)) of 10 MB or more · \(stale.formatted()) not opened in 6 months"
            if !items.isEmpty { chip = ("Review first", "hand.raised") }
        case ClutterCatalog.duplicates.id:
            let sets = report.sets.filter { $0.kind == .duplicates }
            bytes = sets.reduce(0) { $0 + $1.reclaimable }
            line = sets.isEmpty ? "No identical files found"
                : "\(sets.count.formatted()) sets · \(sets.reduce(0) { $0 + $1.members.count - 1 }.formatted()) extra copies"
            if categories.contains(where: { $0.id == ClutterCatalog.unchecked.id && !$0.items.isEmpty }) {
                line += " · some in iCloud"
            }
            if !sets.isEmpty { chip = ("Oldest copy kept", "checkmark.seal") }
        case ClutterCatalog.similar.id:
            let groups = report.sets.filter { $0.kind == .similarImages }
            bytes = groups.reduce(0) { $0 + $1.reclaimable }
            line = groups.isEmpty ? "No look-alike pictures found"
                : "\(items.count.formatted()) pictures in \(groups.count.formatted()) groups"
            if !groups.isEmpty { chip = ("Review first", "hand.raised") }
            let present = flow.index.ids
            peek = Array(groups.sorted { $0.reclaimable > $1.reclaimable }.map(\.keeper).filter(present.contains).prefix(3))
        case ClutterCatalog.tidy.id:
            // M24b: nothing here frees space; the line carries the counts.
            let folders = categories.first { $0.id == ClutterCatalog.emptyFolders.id }?.items.count ?? 0
            count = items.count
            line = items.isEmpty ? "No empty folders or files"
                : "\(folders.formatted()) empty folders · \((items.count - folders).formatted()) zero-byte files"
            if !items.isEmpty { chip = ("Review first", "hand.raised") }
        default:
            bytes = total
            let sources = categories.filter { !$0.items.isEmpty }.count
            line = report.includesDownloads ? "\(Format.items(items.count)) from \(sources) sources"
                : "Your Downloads folder isn't inside the folder you chose"
            if !items.isEmpty {
                // Downloads can go to the Trash (only M21's finished-with leftovers are ticked); placeholders stay list-only.
                chip = items.contains(where: \.canTrash) ? ("Review first", "hand.raised") : ("List only", "eye")
            }
        }
    }
}

/// One lens: a stat tile whose footer holds one chip (or the picture peek) and one action: Move what's
/// preselected, or Review. The card itself opens the review; an empty lens is dimmed and has no action.
private struct LensCard: View {
    let flow: ModuleFlow
    let lens: CategoryGroup
    let summary: LensSummary

    var body: some View {
        let accent = ModuleStyle.of(.myClutter).accent
        let quiet = summary.isEmpty && !summary.needsAccess
        StatTile(symbol: lens.symbol, title: lens.title,
                 value: summary.count.map { .count($0, unit: "items") } ?? .bytes(summary.bytes), detail: summary.line, accent: accent,
                 onOpen: quiet ? nil : { flow.review(group: lens) }, openLabel: "Review \(lens.title)") {
            // The longest footer that fits: chip and "Move 54 MB to Trash", then "Move 54 MB", then the button alone.
            ViewThatFits(in: .horizontal) {
                footer(quiet: quiet, chip: true, long: true)
                footer(quiet: quiet, chip: true, long: false)
                footer(quiet: quiet, chip: false, long: false)
            }
            .frame(minHeight: 34) // same height with or without a button, so the grid stays even
        }
        .opacity(quiet ? 0.62 : 1)
        .help(lens.summary)
        .accessibilityLabel(lens.title)
    }

    private func footer(quiet: Bool, chip showChip: Bool, long: Bool) -> some View {
        HStack(spacing: Metrics.compact) {
            if showChip {
                Group {
                    if summary.needsAccess {
                        StatusChip(need: .fullDiskAccess)
                    } else if !summary.peek.isEmpty {
                        ThumbnailPeek(paths: summary.peek)
                    } else if let chip = summary.chip {
                        Chip(text: chip.text, symbol: chip.symbol)
                    }
                }
                .fixedSize()
            }
            Spacer(minLength: 8)
            action(quiet: quiet, long: long).fixedSize()
        }
    }

    @ViewBuilder private func action(quiet: Bool, long: Bool) -> some View {
        if !summary.preselected.isEmpty {
            let size = Format.bytes(summary.preselected.reduce(0) { $0 + $1.allocatedSize })
            Button(long ? "Move \(size) to \(TrashWording.name)" : "Move \(size)") { flow.requestTrash(summary.preselected) }
                .buttonStyle(SecondaryButtonStyle()) // amber is for the one page action in the header (M22 P2-6)
                .accessibilityLabel("Move preselected \(lens.title) to the \(TrashWording.name)")
        } else if !quiet {
            Button("Review") { flow.review(group: lens) }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityLabel("Review \(lens.title)")
        }
    }
}

/// A small fan of picture thumbnails (read-only, the same loader as the review rows).
private struct ThumbnailPeek: View {
    let paths: [String]

    var body: some View {
        HStack(spacing: -10) {
            ForEach(Array(paths.enumerated()), id: \.element) { index, path in
                ClutterThumbnail(path: path, size: 30)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Palette.cream.opacity(0.35), lineWidth: 1))
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    .rotationEffect(.degrees(Double(index - (paths.count - 1) / 2) * 6))
                    .zIndex(Double(paths.count - index))
            }
        }
        .padding(.leading, Metrics.pair)
        .accessibilityHidden(true)
    }
}
