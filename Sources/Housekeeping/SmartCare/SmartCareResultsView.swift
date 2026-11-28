import HousekeepingCore
import SwiftUI

/// The hero total in the page header, a "grant access" card when a part couldn't read everything, one stat tile per
/// removable part (Cleanup, Duplicates, App Leftovers) and one per insight (privacy, startup). Cards scroll under
/// the header.
struct SmartCareResultsView: View {
    let model: SmartCareModel
    let flow: ModuleFlow
    @Environment(AppModel.self) private var app

    var body: some View {
        if let result = flow.result {
            content(result)
        }
    }

    private var removableParts: [SmartCarePart] { model.scannedParts.filter(\.isRemovable) }
    private var insightParts: [SmartCarePart] { model.scannedParts.filter { !$0.isRemovable } }

    @ViewBuilder private func content(_ result: ModuleResult) -> some View {
        let needing = model.partsNeedingAccess
        Group {
            if model.scannedParts.isEmpty {
                ModuleEmptyState(symbol: "checklist", tint: Palette.mint, title: "Nothing to check", count: "0 checks",
                                 message: "Every check is turned off. Turn on what Smart Care checks in Settings › Scanning.",
                                 surface: .backdrop, actionTitle: "Open Settings") { app.showSettings("scanning") }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Metrics.gap) {
                        if let report = model.report,
                           let recommendation = SmartCareRecommendation.next(result: result, summaries: report.summaries) {
                            SmartCareNextStep(recommendation: recommendation, model: model, flow: flow)
                        }
                        if !needing.isEmpty {
                            AccessCard(parts: needing) { model.openFullDiskAccess() }
                                .staggeredAppear(0)
                        }
                        if !removableParts.isEmpty {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: Metrics.gap)], spacing: Metrics.gap) {
                                ForEach(Array(removableParts.enumerated()), id: \.element) { index, part in
                                    PartCard(flow: flow, part: part, group: model.group(part), summary: model.summary(part))
                                        .staggeredAppear(1 + index)
                                }
                            }
                        }
                        if !insightParts.isEmpty {
                            HStack(spacing: Metrics.compact) {
                                SectionCaption("Worth a look")
                                Text("counted here, handled in their own modules")
                                    .font(TypeScale.caption)
                                    .foregroundStyle(Palette.tertiary)
                            }
                            .padding(.top, Metrics.inset)
                            .padding(.leading, Metrics.tight)
                            .accessibilityElement(children: .combine)
                            .staggeredAppear(4)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Metrics.gap)], spacing: Metrics.gap) {
                                ForEach(Array(insightParts.enumerated()), id: \.element) { index, part in
                                    insightCard(part)
                                        .staggeredAppear(5 + index)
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
        .pageFooter { footer(result) }
    }

    @ViewBuilder private func insightCard(_ part: SmartCarePart) -> some View {
        if let summary = model.summary(part) {
            if part == .privacy {
                PrivacyCard(summary: summary) { model.openProtection() }
            } else {
                StartupCard(summary: summary) { model.openPerformance() }
            }
        }
    }

    private func header(_ result: ModuleResult) -> some View {
        let hasSelection = flow.selectedCount > 0
        let style = ModuleStyle.of(.smartCare)
        return PageHeader(subtitle: "\(Format.bytes(flow.selectedSize)) selected · only items marked safe are preselected",
                          accent: style.accent, eyebrow: (style.symbol, style.title)) {
            if result.allItems.isEmpty {
                Text(model.partsNeedingAccess.isEmpty ? "No removable items" : "Scan needs access")
                    .font(TypeScale.display)
            } else {
                CountingBytes(bytes: result.totalSize, suffix: " found").font(TypeScale.display)
            }
        } actions: {
            Button("Review All") { flow.review() }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(result.allItems.isEmpty)
            Button("Clean \(Format.bytes(flow.selectedSize))") { flow.requestTrash(flow.selectedItems) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!hasSelection)
        }
    }

    private func footer(_ result: ModuleResult) -> some View {
        HStack {
            let seconds = result.finishedAt.timeIntervalSince(result.startedAt)
            let duration = seconds < 0.1 ? "under 0.1 s" : "\(seconds.formatted(.number.precision(.fractionLength(1)))) s"
            let folded = (model.report?.merged ?? 0) + (model.report?.nested ?? 0)
            Text("Scanned in \(duration)"
                 + (folded > 0 ? " · \(Format.items(folded)) found by more than one check, counted once" : "")
                 + " · nothing changes until you confirm")
                .font(TypeScale.caption)
                .foregroundStyle(Palette.tertiary)
                .lineLimit(1)
            Spacer()
            Button {
                flow.startScan()
            } label: {
                Label("Scan Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(LinkButtonStyle())
            .font(TypeScale.caption.weight(.medium))
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, Metrics.control)
    }
}
