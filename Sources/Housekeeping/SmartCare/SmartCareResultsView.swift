import HousekeepingCore
import SwiftUI

/// The hero total in the page header, a "grant access" card when a part couldn't read everything, one stat tile per
/// removable part (Cleanup, Duplicates, App Leftovers) and one per insight (privacy, startup). Cards scroll under
/// the header.
struct SmartCareResultsView: View {
    let model: SmartCareModel
    let flow: ModuleFlow
    @Environment(AppModel.self) private var app
    @State private var memory: MemoryFigures?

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
                        if !result.allItems.isEmpty {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .top, spacing: Metrics.gap) {
                                    resultHero(result)
                                        .frame(minWidth: 260, idealWidth: 300, maxWidth: 370)
                                    resultGroups
                                        .frame(minWidth: 380, maxWidth: .infinity)
                                }
                                VStack(spacing: Metrics.gap) {
                                    resultHero(result)
                                    resultGroups
                                }
                            }
                        } else {
                            resultGroups
                        }
#if !APP_STORE
                        if !result.allItems.isEmpty, app.showsProDiscovery {
                            ProPostScanSuggestion()
                        }
#endif
                        if let report = model.report,
                           let recommendation = SmartCareRecommendation.next(result: result, summaries: report.summaries) {
                            SmartCareNextStep(recommendation: recommendation, model: model, flow: flow)
                        }
                        if !needing.isEmpty {
                            AccessCard(parts: needing) { model.openFullDiskAccess() }
                                .staggeredAppear(0)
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
        .task {
            app.refreshProDiscovery()
            memory = await runBlocking { MemoryFigures.read() }
        }
    }

    private func resultHero(_ result: ModuleResult) -> some View {
        let ratio = result.totalSize > 0 ? Double(flow.selectedMovableSize) / Double(result.totalSize) : 0
        let availableNow = app.diskSpace.disk?.available
        return VStack(spacing: Metrics.gap) {
            OpticalRing(tint: Palette.freeAction, fraction: ratio, side: 248) {
                VStack(spacing: 4) {
                    Text(Format.bytes(result.totalSize))
                        .font(TypeScale.display)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Text("Estimated movable")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.secondary)
                }
            }
            HStack(spacing: Metrics.gap) {
                heroStat("Estimated movable", value: Format.bytes(flow.selectedMovableSize), tint: Palette.freeAction)
                if flow.readiness.heldSize > 0 {
                    Divider().frame(height: 28)
                    heroStat("Won't move as is", value: Format.bytes(flow.readiness.heldSize), tint: Palette.warning)
                }
                Divider().frame(height: 28)
                // Only a measured reading is shown. Moving items to the Trash does not free space until it is emptied.
                heroStat("Available now", value: availableNow.map(Format.bytes) ?? "Unavailable",
                         tint: availableNow == nil ? Palette.warning : Palette.mint)
            }
        }
        .padding(.vertical, Metrics.control)
        .frame(maxWidth: .infinity)
    }

    private func heroStat(_ label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
            Text(value)
                .font(TypeScale.title)
                .monospacedDigit()
                .foregroundStyle(tint)
        }
    }

    @ViewBuilder private var resultGroups: some View {
        if !removableParts.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.compact) {
                Text("Review scan results")
                    .font(TypeScale.title)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(Array(removableParts.enumerated()), id: \.element) { index, part in
                        if index > 0 { Divider().opacity(0.35) }
                        categoryRow(part)
                    }
                }
                .glassSurface(cornerRadius: Metrics.panelRadius, tint: Palette.freeAction.opacity(0.05))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func categoryRow(_ part: SmartCarePart) -> some View {
        let group = model.group(part)
        let items = group.map { flow.items(in: $0) } ?? []
        let total = items.reduce(Int64(0)) { $0 + $1.allocatedSize }
        let selectedCount = items.filter { flow.isSelected($0) }.count
        let allSelected = !items.isEmpty && selectedCount == items.count
        let needsAccess = model.summary(part)?.needsFullDiskAccess ?? false
        return HStack(spacing: Metrics.control) {
            Button {
                flow.toggleAll(items)
            } label: {
                Image(systemName: allSelected ? "checkmark.square.fill" : (selectedCount > 0 ? "minus.square.fill" : "square"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(selectedCount > 0 ? Palette.freeAction : Palette.tertiary)
            }
            .buttonStyle(.plain)
            .disabled(items.isEmpty)
            .accessibilityLabel("Toggle \(part.title)")

            IconTile(symbol: part.symbol, accent: Palette.freeAction, size: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(part.title)
                    .font(TypeScale.bodyStrong)
                    .foregroundStyle(.primary)
                Text(part.cardDetail)
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(items.isEmpty && needsAccess ? "Needs access" : Format.bytes(total))
                .font(TypeScale.bodyStrong)
                .monospacedDigit()
                .foregroundStyle(items.isEmpty && needsAccess ? AnyShapeStyle(Palette.warning) : AnyShapeStyle(.primary))
        }
        .padding(.horizontal, Metrics.inner)
        .padding(.vertical, Metrics.control)
        .contentShape(Rectangle())
        .onTapGesture {
            if let group, !items.isEmpty { flow.review(group: group) }
        }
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
        let style = ModuleStyle.of(.smartCare)
        let held = flow.readiness.heldCount
        let subtitle = "\(Format.bytes(flow.selectedMovableSize)) estimated movable"
            + (held > 0 ? " · \(Format.items(held)) selected won't move as is" : "")
            + " · only items marked safe are preselected"
        return PageHeader(subtitle: subtitle,
                          accent: style.accent, eyebrow: (style.symbol, style.title)) {
            if result.allItems.isEmpty {
                Text(model.partsNeedingAccess.isEmpty ? "No removable items" : "Scan needs access")
                    .font(TypeScale.display)
            } else {
                Text("Scan Results").font(TypeScale.display)
            }
        } actions: {
            Button("Review All") { flow.review() }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(result.allItems.isEmpty)
            Text("\(Format.bytes(result.totalSize)) found")
                .font(TypeScale.bodyStrong).monospacedDigit().foregroundStyle(Palette.secondary)
        }
    }

    private func footer(_ result: ModuleResult) -> some View {
        let disk = app.diskSpace.disk
        let diskRatio = disk.map { $0.total > 0 ? Double($0.used) / Double($0.total) : 0 } ?? 0
        let memTotal = Double(ProcessInfo.processInfo.physicalMemory)
        let memUsed = Double(memory?.used ?? 0)
        let memRatio = memTotal > 0 ? min(1, memUsed / memTotal) : 0
        let healthLabel = model.partsNeedingAccess.isEmpty ? (result.totalSize == 0 ? "Clean" : "Good") : "Needs access"
        let healthTint = model.partsNeedingAccess.isEmpty ? Palette.mint : Palette.warning

        return HStack(spacing: Metrics.gap) {
            statusBar(title: "Macintosh HD",
                      detail: disk.map { "\(DiskSpaceFormat.bytes($0.available)) free" } ?? "—",
                      fraction: diskRatio,
                      tint: Palette.auroraWarm)
            statusBar(title: "Memory",
                      detail: memory.map { Format.memory($0.used) } ?? "—",
                      fraction: memRatio,
                      tint: Palette.mint)
            HStack(spacing: Metrics.compact) {
                Image(systemName: "heart.text.square.fill")
                    .foregroundStyle(healthTint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Mac Health")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.secondary)
                    Text(healthLabel)
                        .font(TypeScale.bodyStrong)
                        .foregroundStyle(healthTint)
                }
            }
            .padding(.horizontal, Metrics.control)
            .padding(.vertical, Metrics.tight)
            .glassSurface(cornerRadius: Metrics.cardRadius, tint: healthTint.opacity(0.08))

            Spacer()

            ReplaceScanButton(title: "Scan Again", symbol: "arrow.clockwise",
                              needsConfirmation: !result.allItems.isEmpty) { flow.startScan() }
            .buttonStyle(SecondaryButtonStyle())

            Button {
                flow.requestTrash(flow.selectedItems)
            } label: {
                Label(flow.selectedMovableCount > 0
                      ? "Review Selected (\(Format.bytes(flow.selectedMovableSize)) est.)"
                      : "Review Selected", systemImage: "trash")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(flow.selectedCount == 0)
            .accessibilityHint("Opens confirmation before moving files to the \(TrashWording.name)")
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, Metrics.control)
    }

    private func statusBar(title: String, detail: String, fraction: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                Text(detail)
                    .font(TypeScale.caption)
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.stroke.opacity(0.35))
                    Capsule().fill(tint).frame(width: max(4, geo.size.width * min(1, max(0, fraction))))
                }
            }
            .frame(width: 120, height: 5)
        }
    }
}
