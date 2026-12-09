import HousekeepingCore
import SwiftUI

/// The page header: "4.56 GB moved to the Trash this month" with a rolling number, this month's counts, compact
/// week and all-time tiles on the right, then this month's split by module.
struct HistoryHeader: View {
    let model: HistoryModel

    var body: some View {
        let month = model.totals(.month)
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(subtitle: subline(month), accent: Palette.mint, eyebrow: ("clock.arrow.circlepath", "Recovery Centre")) {
                hero(month)
            } actions: {
                let week = model.totals(.week)
                let all = model.totals(.allTime)
                HistoryStatTile(title: "This week", bytes: week.bytesMoved, count: week.itemsMoved,
                                detail: Format.items(week.itemsMoved))
                HistoryStatTile(title: "All time", bytes: all.bytesMoved, count: all.actions,
                                detail: all.actions == 1 ? "1 action" : "\(all.actions) actions")
            }
            .padding(.horizontal, -Metrics.page + 16) // the panels sit 12 pt from the edge; text lines up inside
            if month.bytesMoved > 0 {
                ModuleShareBar(totals: month)
                    .padding(.horizontal, Metrics.section)
                    .padding(.bottom, Metrics.pair)
                    .transition(.blurFade)
            }
        }
    }

    @ViewBuilder private func hero(_ month: HistoryTotals) -> some View {
        if month.bytesMoved > 0 {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.control) {
                CountingBytes(bytes: month.bytesMoved).font(TypeScale.display)
                Text("moved to the \(TrashWording.name) this month")
                    .font(TypeScale.title)
                    .foregroundStyle(Palette.secondary)
                    .minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text("Nothing moved to the \(TrashWording.name) this month").font(TypeScale.page)
        }
    }

    private func subline(_ month: HistoryTotals) -> String {
        var parts = [month.actions == 1 ? "1 action this month" : "\(month.actions) actions this month"]
        if month.itemsMoved > 0 { parts.append("\(Format.items(month.itemsMoved)) moved") }
        if month.bytesPutBack > 0 { parts.append("\(Format.bytes(month.bytesPutBack)) put back") }
        return parts.joined(separator: " · ")
    }
}

/// A compact glass tile with a rolling byte count, in the header's action slot.
private struct HistoryStatTile: View {
    let title: String
    let bytes: Int64
    /// The figure in `detail`, so it rolls in the right direction.
    let count: Int
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            SectionCaption(title)
            CountingBytes(bytes: bytes)
                .font(TypeScale.title)
                .fontDesign(.rounded)
            Text(detail)
                .font(TypeScale.caption)
                .foregroundStyle(Palette.tertiary)
                .monospacedDigit()
                .rollingNumber(Double(count))
        }
        .padding(.horizontal, Metrics.section)
        .padding(.vertical, 11)
        .frame(minWidth: 128, alignment: .leading)
        .glassSurface(cornerRadius: Metrics.glassRadius)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(Format.bytes(bytes)) moved to the \(TrashWording.name), \(detail)")
    }
}

/// This month's moves split by module: accent segments on a glass track, with a legend.
private struct ModuleShareBar: View {
    let totals: HistoryTotals
    @State private var grown = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let shares = totals.modulesByBytes
        let total = Double(max(totals.bytesMoved, 1))
        VStack(alignment: .leading, spacing: Metrics.compact) {
            GeometryReader { geometry in
                let spacing: CGFloat = 3
                let width = max(0, geometry.size.width - spacing * CGFloat(max(shares.count - 1, 0)))
                HStack(spacing: spacing) {
                    ForEach(shares, id: \.module) { share in
                        let accent = ModuleStyle.of(share.module).accent
                        Capsule()
                            .fill(LinearGradient(colors: [accent.opacity(0.95), accent.opacity(0.65)],
                                                 startPoint: .top, endPoint: .bottom))
                            .frame(width: max(6, width * CGFloat(Double(share.bytes) / total) * (grown ? 1 : 0)))
                            .shadow(color: accent.opacity(0.45), radius: 6)
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 6)
            .padding(3)
            .glassCapsule()
            // Each entry stays on one line; with many modules the legend takes two rows.
            ViewThatFits(in: .horizontal) {
                legendRow(shares[...])
                VStack(alignment: .leading, spacing: Metrics.inset) {
                    legendRow(shares.prefix((shares.count + 1) / 2))
                    legendRow(shares.suffix(shares.count / 2))
                }
            }
        }
        .onAppear { Motion.perform(reduceMotion, Motion.spring.delay(0.15)) { grown = true } }
        .animation(reduceMotion ? nil : Motion.spring, value: shares.map(\.bytes))
        // The chart in words: each module's bytes and share of this month, largest first.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Moved this month, by module")
        .accessibilityValue(shares.map { share in
            let percent = Int((Double(share.bytes) / total * 100).rounded())
            return "\(ModuleStyle.of(share.module).title) \(Format.bytes(share.bytes)), \(percent) percent"
        }.joined(separator: "; "))
    }

    private func legendRow(_ shares: ArraySlice<(module: ModuleID, bytes: Int64)>) -> some View {
        HStack(spacing: Metrics.section) {
            ForEach(shares, id: \.module) { share in
                let style = ModuleStyle.of(share.module)
                HStack(spacing: Metrics.inset) {
                    Circle().fill(style.accent).frame(width: 6, height: 6)
                    Text(style.title).foregroundStyle(Palette.secondary)
                    Text(Format.bytes(share.bytes)).foregroundStyle(Palette.tertiary).monospacedDigit()
                }
                .font(TypeScale.caption)
                .lineLimit(1)
                .fixedSize()
            }
        }
    }
}
