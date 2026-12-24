import HousekeepingCore
import SwiftUI

/// Browser privacy: a heading per browser profile and a row per trace. Selected traces go with the page's Move to Trash.
struct BrowserPrivacyCard: View {
    let model: ProtectionModel

    var body: some View {
        let report = model.report
        let browsers = report?.browsers ?? []
        let traces = report?.traces.filter { !$0.isEmpty && $0.removable }.count ?? 0
        let kinds = Set(browsers.map(\.browser)).count
        M5SectionCard(id: ProtectionModel.Section.privacy.rawValue, title: "Browser Privacy",
                      detail: kinds == 0 ? nil : "\(traces) traces · \(kinds == 1 ? "1 browser" : "\(kinds) browsers")",
                      note: "History, cookies and other traces, per browser and profile. Review before moving; recovery depends on recorded history.",
                      badge: browsers.contains(where: \.needsFullDiskAccess)
                          ? ("lock.shield", Palette.warning, "needs Full Disk Access") : nil) {
            EmptyView()
        } content: {
            if browsers.isEmpty {
                M5EmptyState(symbol: "safari", tint: IconTile.neutral, title: "No supported browsers", count: "0 browsers",
                             message: "Safari, Chrome and Firefox weren't found on this Mac, so there's nothing to clear here.")
            } else {
                VStack(alignment: .leading, spacing: Metrics.inner) {
                    ForEach(browsers) { browser in
                        BrowserSection(model: model, report: browser)
                    }
                }
            }
        }
    }
}

struct ProtectionMessageBanner: View {
    let model: ProtectionModel

    var body: some View {
        if let message = model.message {
            PaneResultBanner(symbol: message.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                             tint: message.isError ? Palette.warning : Palette.mint, text: message.text,
                             undo: model.lastBatch == nil ? nil : { model.undo() },
                             openTrash: model.lastBatch == nil ? nil : { model.openTrash() },
                             undoing: model.working.contains(.undo),
                             failure: message.isError ? model.errorCount : nil,
                             dismiss: { model.message = nil })
        }
    }
}

/// A browser profile: its icon, name and profile, then its traces. An open browser gets the one chip.
private struct BrowserSection: View {
    let model: ProtectionModel
    let report: BrowserReport

    var body: some View {
        let info = BrowserCatalog.info(report.browser)
        let total = report.traces.reduce(Int64(0)) { $0 + $1.bytes }
        VStack(alignment: .leading, spacing: Metrics.tight) {
            M5GroupHeader(icon: .app(bundleID: info.primaryBundleID, fallback: report.browser == .safari ? "safari" : "globe"),
                          title: report.name, detail: report.profile?.name) {
                if model.running.contains(report.browser) {
                    Chip(text: "Open: quit it before cleaning", symbol: "exclamationmark.circle", tint: Palette.warning)
                        .transition(.opacity)
                } else if total > 0 {
                    Text(Format.bytes(total))
                        .font(TypeScale.rowTitle)
                        .foregroundStyle(Palette.cream)
                        .monospacedDigit()
                        .padding(.trailing, 2)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Divider().opacity(0.18).padding(.horizontal, Metrics.tight)
            if report.needsFullDiskAccess {
                Label("\(report.name)'s data needs Full Disk Access.", systemImage: "lock")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.warning)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            }
            ForEach(report.traces) { trace in TraceRow(model: model, trace: trace) }
        }
        .padding(Metrics.inner)
        .background {
            let shape = RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
            shape.fill(Palette.panel)
                .overlay(shape.strokeBorder(Palette.stroke))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(report.profile.map { "\(report.name), \($0.name)" } ?? report.name)
    }
}

/// A trace: checkbox, kind tile, title over what's stored, its size. Notes sit behind a quiet ⓘ under the pointer.
private struct TraceRow: View {
    let model: ProtectionModel
    let trace: PrivacyTrace
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let isPasswords = trace.kinds.contains(.passwords)
        let listOnly = isPasswords || !trace.removable
        ListRow(title: trace.title, subtitle: trace.countText, value: trace.bytes > 0 ? Format.bytes(trace.bytes) : nil,
                icon: .tile(trace.kinds.first?.symbol ?? "doc", trace.canSelect ? ModuleStyle.of(.protection).accent : IconTile.neutral),
                iconSize: 26,
                titleSymbol: trace.kinds.count > 1 ? ("link", Palette.tertiary, "Several kinds share one file") : nil) {
            SelectBox(checked: model.selectedTraces.contains(trace.id), enabled: trace.canSelect, label: trace.title) {
                model.toggle(trace)
            }
        } trailing: {
            HStack(spacing: 6) {
                if let note = noteText(isPasswords: isPasswords) {
                    // Clearer resting contrast while staying in Tab order (M22 KB-10).
                    InfoPopoverButton(text: note).opacity(hovering ? 1 : 0.72)
                }
                if listOnly { Chip(text: "List only", symbol: "eye") }
            }
        }
        .onHover { inside in Motion.perform(reduceMotion, Motion.quick) { hovering = inside } }
        .onTapGesture { model.toggle(trace) }
        // One element: the trace, then count, size and state; the ⓘ note becomes the hint.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isToggle) // clicking toggles; VoiceOver gets the same default action (M22 VO-4)
        .accessibilityAction { model.toggle(trace) }
        .accessibilityLabel(trace.title)
        .accessibilityValue(accessibilityValue(listOnly: listOnly))
        .accessibilityHint(noteText(isPasswords: isPasswords) ?? "")
        .accessibilityAddTraits(model.selectedTraces.contains(trace.id) ? .isSelected : [])
        .accessibilityActions {
            if trace.canSelect {
                Button(model.selectedTraces.contains(trace.id) ? "Deselect" : "Select") { model.toggle(trace) }
            }
        }
    }

    private func noteText(isPasswords: Bool) -> String? {
        if trace.isEmpty && !isPasswords { return "Nothing stored right now." + (trace.note.map { " " + $0 } ?? "") }
        return trace.note
    }

    private func accessibilityValue(listOnly: Bool) -> String {
        var parts = [trace.countText]
        if trace.bytes > 0 { parts.append(Format.bytes(trace.bytes)) }
        if trace.kinds.count > 1 { parts.append("shared file") }
        if listOnly {
            parts.append("list only")
        } else {
            parts.append(trace.canSelect ? (model.selectedTraces.contains(trace.id) ? "selected" : "not selected") : "locked")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Recent items: a row per list (apps, documents, servers, each app's Open Recent).
struct RecentItemsCard: View {
    let model: ProtectionModel

    var body: some View {
        let report = model.report?.recentItems
        let lists = report?.lists ?? []
        let recent = lists.compactMap(\.itemCount).reduce(0, +)
        M5SectionCard(id: ProtectionModel.Section.recent.rawValue, title: "Recent Items", detail: Format.items(recent),
                      note: "The lists behind the Apple menu's Recent Items and each app's Open Recent menu.") {
            EmptyView()
        } content: {
            if lists.isEmpty {
                if report?.needsFullDiskAccess == true {
                    M5FullDiskAccessState(message: "macOS keeps the recent-items lists private. Allow HouseKeeper under Full Disk Access, then check again.")
                } else {
                    M5EmptyState(symbol: "clock.arrow.circlepath", tint: Palette.mint, title: "No recent-items lists",
                                 count: "0 items", message: "macOS hasn't stored any recent apps, documents or servers yet.")
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lists) { RecentListRow(model: model, list: $0) }
                }
                Label(RecentList.note, systemImage: "info.circle")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
            }
        }
    }
}

private struct RecentListRow: View {
    let model: ProtectionModel
    let list: RecentList

    var body: some View {
        let selected = model.selectedRecent.contains(list.kind)
        ListRow(title: list.kind.title, subtitle: list.countText, value: list.bytes > 0 ? Format.bytes(list.bytes) : nil,
                icon: .tile(list.kind.symbol, list.canSelect ? ModuleStyle.of(.protection).accent : IconTile.neutral),
                iconSize: 26) {
            SelectBox(checked: selected, enabled: list.canSelect, label: list.kind.title) { model.toggle(list) }
        } trailing: {
            EmptyView()
        }
        .onTapGesture { model.toggle(list) }
        .help(list.canSelect ? "" : "Nothing stored right now.")
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isToggle) // clicking toggles; VoiceOver gets the same default action (M22 VO-4)
        .accessibilityAction { model.toggle(list) }
        .accessibilityLabel(list.kind.title)
        .accessibilityValue(accessibilityValue(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityActions {
            if list.canSelect {
                Button(selected ? "Deselect" : "Select") { model.toggle(list) }
            }
        }
    }

    private func accessibilityValue(selected: Bool) -> String {
        let state = list.canSelect ? (selected ? "selected" : "not selected") : "nothing stored right now"
        return [list.countText, list.bytes > 0 ? Format.bytes(list.bytes) : "", state].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
