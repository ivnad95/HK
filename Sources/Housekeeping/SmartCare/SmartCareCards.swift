import HousekeepingCore
import SwiftUI

/// A removable part: its size after de-duplication and what it is, then one chip and one action (Clean what's
/// preselected, or Review). Clicking the card opens its review.
struct PartCard: View {
    let flow: ModuleFlow
    let part: SmartCarePart
    let group: CategoryGroup?
    let summary: SmartCarePartSummary?

    var body: some View {
        let items = group.map { flow.items(in: $0) } ?? []
        let total = items.reduce(Int64(0)) { $0 + $1.allocatedSize }
        let selected = items.filter { flow.isSelected($0) }
        let selectedSize = selected.reduce(Int64(0)) { $0 + $1.allocatedSize }
        let needsAccess = summary?.needsFullDiskAccess ?? false
        // Only promise a size on the button when nothing selected is held back; otherwise the sheet shows the split.
        let cleanSize = flow.readiness.heldCount == 0 ? Format.bytes(selectedSize) : nil
        let review: (() -> Void)? = group.flatMap { group in items.isEmpty ? nil : { flow.review(group: group) } }
        StatTile(symbol: part.symbol, title: part.title,
                 value: items.isEmpty && needsAccess ? .text("Needs access") : .bytes(total),
                 detail: part.cardDetail, accent: part.accent,
                 onOpen: review, openLabel: "Review \(part.title), \(Format.items(items.count))") {
            // The size on the button when the card is wide enough; a plain "Clean" in a narrow column.
            ViewThatFits(in: .horizontal) {
                footer(items: items, selected: selected, needsAccess: needsAccess, review: review,
                       cleanTitle: cleanSize.map { "Clean \($0)" } ?? "Clean",
                       cleanSize: cleanSize)
                footer(items: items, selected: selected, needsAccess: needsAccess, review: review, cleanTitle: "Clean",
                       cleanSize: cleanSize)
            }
        }
    }

    private func footer(items: [ScanItem], selected: [ScanItem], needsAccess: Bool, review: (() -> Void)?,
                        cleanTitle: String, cleanSize: String?) -> some View {
        let selectedSize = selected.reduce(Int64(0)) { $0 + $1.allocatedSize }
        return HStack(alignment: .firstTextBaseline, spacing: Metrics.compact) {
            chip(items: items, selected: selected, needsAccess: needsAccess)
                .fixedSize()
            Spacer(minLength: 8)
            if !selected.isEmpty {
                Button(cleanTitle) { flow.requestTrash(selected) }
                    .buttonStyle(SecondaryButtonStyle()) // amber is for the one page action in the header (M22 P2-6)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel("Clean \(cleanSize ?? Format.bytes(selectedSize)) from \(part.title)")
            } else if let review {
                Button("Review", action: review)
                    .buttonStyle(SecondaryButtonStyle())
                    .fixedSize()
                    .accessibilityLabel("Review \(part.title)")
            }
        }
    }

    /// The one chip: what needs attention first, otherwise how many items there are.
    @ViewBuilder private func chip(items: [ScanItem], selected: [ScanItem], needsAccess: Bool) -> some View {
        let actionable = items.contains(where: \.canTrash)
        if needsAccess {
            StatusChip(need: .fullDiskAccess)
        } else if items.isEmpty {
            Chip(text: "Nothing found", symbol: "checkmark", tint: Palette.mint)
        } else if !actionable {
            Chip(text: "List only", symbol: "eye")
        } else if selected.isEmpty {
            Chip(text: "Review first", symbol: "hand.raised")
        } else {
            Chip(text: Format.items(items.count), symbol: "doc.on.doc")
        }
    }
}

/// An insight as a stat tile: its count, one line of what it means, one chip and the way to its own module (the
/// whole card goes there too).
private struct InsightTile<ChipView: View>: View {
    let part: SmartCarePart
    let value: String
    let text: String
    /// The longer explanation, on hover.
    var help: String?
    let action: String
    let open: () -> Void
    @ViewBuilder let chip: () -> ChipView

    var body: some View {
        StatTile(symbol: part.symbol, title: part.title, value: .text(value), detail: text, accent: part.accent,
                 onOpen: open, openLabel: action) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.compact) {
                chip()
                Spacer(minLength: 8)
                Button(action, action: open)
                    .buttonStyle(SecondaryButtonStyle())
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .help(help ?? "")
    }
}

/// Browser traces: counted only. Clearing signs you out of sites, so it happens in Protection.
struct PrivacyCard: View {
    let summary: SmartCarePartSummary
    let open: () -> Void

    var body: some View {
        let insight = summary.privacy ?? PrivacyInsight()
        let blocked = insight.traces == 0 && summary.needsFullDiskAccess
        InsightTile(part: .privacy, value: blocked ? "Needs access" : summary.valueText ?? "", text: text(insight),
                    help: insight.traces > 0 ? "Clearing them signs you out of websites, so you choose them in Privacy & Integrity." : nil,
                    action: insight.traces > 0 ? "Review in Privacy & Integrity" : "Open Privacy & Integrity", open: open) {
            if summary.needsFullDiskAccess {
                StatusChip(need: .fullDiskAccess)
            } else if insight.traces == 0 {
                Chip(text: "Nothing to clear", symbol: "checkmark", tint: Palette.mint)
            } else if insight.items > 0 {
                Chip(text: "\(insight.items.formatted()) entries", symbol: "list.bullet")
            }
        }
    }

    private func text(_ insight: PrivacyInsight) -> String {
        var lines: [String] = []
        if insight.traces > 0 {
            lines.append("History, cookies and website data in \(ListFormatter.localizedString(byJoining: insight.browsers)).")
        } else {
            lines.append(summary.needsFullDiskAccess ? "Some browser data couldn't be checked." : "No browser history or cookies to clear.")
        }
        if !insight.locked.isEmpty {
            lines.append("\(ListFormatter.localizedString(byJoining: insight.locked)) can only be checked with Full Disk Access.")
        }
        return lines.joined(separator: " ")
    }
}

/// Background items that are unsigned, imitate Apple's names, or point to a missing program.
struct StartupCard: View {
    let summary: SmartCarePartSummary
    let open: () -> Void

    var body: some View {
        let insight = summary.startup ?? StartupInsight()
        InsightTile(part: .startup, value: summary.valueText ?? "Needs access", text: text(insight), help: names(insight),
                    action: insight.attention > 0 ? "Review in Resource Monitor" : "Open Resource Monitor", open: open) {
            if summary.needsFullDiskAccess {
                StatusChip(need: .fullDiskAccess)
            } else if insight.attention == 0 {
                Chip(text: "Nothing flagged", symbol: "checkmark", tint: Palette.mint)
            } else if insight.flagged > 0 {
                Chip(text: "\(insight.flagged) flagged" + (insight.broken > 0 ? " · \(insight.broken) broken" : ""),
                     symbol: "exclamationmark.shield", tint: Palette.warning)
            } else if insight.broken > 0 {
                Chip(text: "\(insight.broken) broken", symbol: "bolt.horizontal")
            }
        }
    }

    private func text(_ insight: StartupInsight) -> String {
        guard insight.attention > 0 else {
            if summary.needsFullDiskAccess { return "Some background items couldn't be checked. Allow access and scan again for a complete result." }
            return insight.total == 0 ? "No background items were found." : "All \(insight.total) background items look fine."
        }
        return "\(insight.attention) of \(insight.total) background items are unsigned, look like Apple's own, or point to a missing program."
    }

    /// "Including X and Y.", on hover.
    private func names(_ insight: StartupInsight) -> String? {
        guard insight.attention > 0, !insight.names.isEmpty else { return nil }
        return "Including \(ListFormatter.localizedString(byJoining: Array(insight.names.prefix(2))))."
    }
}

/// Shown when any part couldn't read everything: what's affected, and the way to fix it.
struct AccessCard: View {
    let parts: [SmartCarePart]
    let open: () -> Void

    var body: some View {
        let names = ListFormatter.localizedString(byJoining: parts.map(\.title))
        HStack(spacing: Metrics.gap) {
            IconTile(symbol: "lock.shield", accent: Palette.warning, size: 36)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text("Grant access to check everything").font(TypeScale.headline).accessibilityAddTraits(.isHeader)
                Text("macOS kept some places private, so \(names) couldn't look everywhere. Allow HouseKeeper under Full Disk Access in System Settings, then scan again.")
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button("Open System Settings", action: open)
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityLabel("Open Full Disk Access in System Settings")
        }
        .padding(Metrics.section)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Metrics.glassRadius, tint: Palette.warning.opacity(0.12))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Needs Full Disk Access")
    }
}

extension SmartCarePart {
    /// What a removable part's card holds, short enough for two lines in a three-column grid (the safety note
    /// for duplicates included).
    var cardDetail: String {
        switch self {
        case .cleanup: "Caches, logs and junk that apps rebuild on their own."
        case .duplicates: "Exact copies in your home folder. One of each always stays."
        case .leftovers: "Files of removed apps, and installers you no longer need."
        case .privacy, .startup: explanation
        }
    }
}
