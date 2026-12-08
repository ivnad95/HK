import HousekeepingCore
import SwiftUI

/// One app: disclosure, checkbox, icon, name over version · vendor · last opened, one status chip and the size.
/// Expands to its components.
struct AppRow: View, Equatable {
    @Environment(AppModel.self) private var shell
    @Environment(\.reduceMotionEffective) private var reduceMotion
    let model: UninstallerModel
    let app: AppRecord
    /// Passed as values so a change to one app's state re-runs that row only (M26 P20).
    let selected: Bool
    let expanded: Bool
    let running: Bool

    nonisolated static func == (lhs: AppRow, rhs: AppRow) -> Bool {
        lhs.model === rhs.model && lhs.app == rhs.app && lhs.selected == rhs.selected && lhs.expanded == rhs.expanded
            && lhs.running == rhs.running
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListRow(title: app.name, subtitle: subtitle, minHeight: 52) {
                HStack(spacing: Metrics.inset) {
                    DisclosureChevron(expanded: Binding(get: { expanded }, set: { _ in model.toggleExpanded(app) }),
                                      visible: true, label: app.name)
                    TriCheckbox(state: selected ? .all : .none, enabled: app.canUninstall,
                                label: app.name) { model.toggle(app) }
                    AppBundleIcon(url: app.url, size: 32)
                        .shadow(color: .black.opacity(0.28), radius: 3, y: 1.5)
                        .padding(.leading, Metrics.pair)
                }
            } trailing: {
                chip
                Text(Format.bytes(app.allocatedSize))
                    .font(TypeScale.rowDetail)
                    .monospacedDigit()
                    .foregroundStyle(selected ? Palette.cream : Palette.secondary)
                    .rollingNumber(Double(app.allocatedSize))
                    .frame(width: 72, alignment: .trailing)
            }
            .onTapGesture { model.toggle(app) }
            .contextMenu {
                Button("Reveal in Finder") { shell.reveal(app.url) }
                Button(expanded ? "Hide Related Files" : "Show Related Files") { model.toggleExpanded(app) }
            }
            // One element per app: name and version, then size, vendor, flags and selection state.
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isToggle) // clicking toggles; VoiceOver gets the same default action (M22 VO-4)
            .accessibilityAction { model.toggle(app) }
            .accessibilityLabel(app.version.map { "\(app.name), version \($0)" } ?? app.name)
            .accessibilityValue(accessibilityValue(selected: selected, expanded: expanded))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityActions {
                if app.canUninstall { Button(selected ? "Deselect" : "Select") { model.toggle(app) } }
                Button(expanded ? "Hide related files" : "Show related files") { model.toggleExpanded(app) }
                Button("Reveal in Finder") { shell.reveal(app.url) }
            }

            if expanded {
                ComponentList(model: model, app: app)
                    .transition(.opacity)
            }
        }
        .background {
            if expanded {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.cream.opacity(0.045)) // tuned: between rowRadius and glassRadius
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Palette.cream.opacity(0.07), lineWidth: 0.5))
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: expanded)
    }

    private func accessibilityValue(selected: Bool, expanded: Bool) -> String {
        var parts = [Format.bytes(app.allocatedSize), detail]
        if running { parts.append("running") }
        if app.isAppStore { parts.append("from the App Store") }
        if app.signing.status == .unsigned { parts.append("unsigned") } else if app.signing.status == .adHoc { parts.append("ad-hoc signed") }
        if app.isUnused() { parts.append("unused") }
        if app.needsOwnerRights && app.canUninstall { parts.append("needs administrator") }
        parts.append(app.lockReason.map { "locked: \($0)" } ?? (selected ? "selected" : "not selected"))
        if expanded { parts.append("related files shown") }
        return parts.joined(separator: ", ")
    }

    /// Vendor (or bundle ID) and when it was last opened.
    private var detail: String {
        // The vendor when the signature names one; otherwise the bundle ID (the chip shows the signing problem).
        let named = app.signing.status == .developer || app.signing.status == .apple
        var parts = [named ? app.vendorDisplayName : (app.bundleID ?? "No bundle ID")]
        if let used = app.lastUsed {
            parts.append("Last opened \(Format.date(used))")
        } else if let added = app.dateAdded {
            parts.append("Not opened since it was added on \(Format.date(added))")
        }
        return parts.joined(separator: " · ")
    }

    private var subtitle: String {
        app.version.map { "\($0) · \(detail)" } ?? detail
    }

    private struct Flag {
        let text: String
        let symbol: String
        var tint = Palette.secondary
    }

    /// Everything worth flagging, most important first. The row shows the first as its one chip; the chip's
    /// tooltip lists them all (VoiceOver reads them in the row's value).
    private var flags: [Flag] {
        var flags: [Flag] = []
        if running { flags.append(Flag(text: "Running", symbol: "play.circle", tint: Palette.mint)) }
        if app.needsOwnerRights && app.canUninstall { flags.append(Flag(text: "Needs administrator", symbol: "person.badge.key")) }
        if app.signing.status == .unsigned {
            flags.append(Flag(text: "No developer signature", symbol: "exclamationmark.shield", tint: Palette.warning))
        } else if app.signing.status == .adHoc {
            flags.append(Flag(text: "Self-signed", symbol: "exclamationmark.shield", tint: Palette.warning))
        }
        if app.isUnused() { flags.append(Flag(text: "Unused", symbol: "moon.zzz")) }
        if app.isAppStore { flags.append(Flag(text: "App Store", symbol: "bag")) }
        return flags
    }

    @ViewBuilder private var chip: some View {
        if let reason = app.lockReason {
            Chip(text: reason, symbol: "lock")
                .help(([reason] + flags.map(\.text)).joined(separator: " · "))
        } else if let first = flags.first {
            Chip(text: first.text, symbol: first.symbol, tint: first.tint)
                .help(first.text == "Needs administrator"
                      ? "Your account can't move this app (App Store and installer apps are often owned by the system). HouseKeeper doesn't ask for administrator rights, so drag it to the \(TrashWording.name) in Finder instead."
                      : flags.map(\.text).joined(separator: " · "))
        }
    }
}

/// The expanded component groups of one app: a caption per kind, then its files. Placeholder rows while they're found.
private struct ComponentList: View {
    let model: UninstallerModel
    let app: AppRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let components = model.components[app.id] {
                ForEach(ComponentKind.allCases.filter { kind in components.contains { $0.kind == kind } }, id: \.self) { kind in
                    let items = components.filter { $0.kind == kind }
                    HStack(spacing: Metrics.compact) {
                        SectionCaption(kind.title)
                        Badge(text: "\(items.count)")
                            .accessibilityLabel(Format.items(items.count))
                        Spacer()
                        if items.contains(where: { $0.url != nil }) {
                            let bytes = items.reduce(Int64(0)) { $0 + $1.allocatedSize }
                            Text(Format.bytes(bytes))
                                .font(TypeScale.caption)
                                .foregroundStyle(Palette.tertiary)
                                .monospacedDigit()
                                .rollingNumber(Double(bytes))
                        }
                    }
                    .padding(.horizontal, Metrics.control)
                    .padding(.top, Metrics.control)
                    .padding(.bottom, Metrics.pair)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    ForEach(items) { component in ComponentRow(model: model, app: app, component: component) }
                }
                if model.measuring.contains(app.id) {
                    HStack(spacing: Metrics.inset) {
                        WorkingSpinner(size: 11).accessibilityHidden(true)
                        Text("Measuring and checking installer receipts…").font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                            .workingText()
                    }
                    .padding(.horizontal, Metrics.control)
                    .padding(.top, Metrics.inset)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { index in
                        SkeletonRow(iconSize: 24, seed: index, minHeight: 40)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Looking for related files")
            }
        }
        .padding(.leading, 44) // checkboxes line up under the app's icon
        .padding(.trailing, Metrics.tight)
        .padding(.bottom, Metrics.compact)
    }
}

private struct ComponentRow: View {
    @Environment(AppModel.self) private var shell
    let model: UninstallerModel
    let app: AppRecord
    let component: AppComponent

    var body: some View {
        let selectable = app.canUninstall && (component.kind == .binaries || component.canTrash || component.packageID != nil)
        let selected = model.isComponentSelected(component, of: app)
        ListRow(title: component.title, subtitle: component.detail, value: sizeText,
                icon: .tile(component.kind.symbol, IconTile.neutral), iconSize: 24, minHeight: 40,
                titleTruncation: .middle,
                titleSymbol: component.risk == .review && selectable
                    ? ("hand.raised.fill", Palette.warning.opacity(0.85), "Not preselected: check before removing") : nil) {
            TriCheckbox(state: selected ? .all : .none, enabled: selectable, label: component.title) {
                model.toggle(component, of: app)
            }
        } trailing: {
            EmptyView()
        }
        .onTapGesture { model.toggle(component, of: app) }
        .contextMenu {
            if let url = component.url { Button("Reveal in Finder") { shell.reveal(url) } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isToggle) // clicking toggles; VoiceOver gets the same default action (M22 VO-4)
        .accessibilityAction { model.toggle(component, of: app) }
        .accessibilityLabel(component.title)
        .accessibilityValue(accessibilityValue(selectable: selectable))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityActions {
            if selectable {
                Button(selected ? "Deselect" : "Select") { model.toggle(component, of: app) }
            }
            if let url = component.url { Button("Reveal in Finder") { shell.reveal(url) } }
        }
    }

    private var sizeText: String {
        if component.url == nil { return component.kind == .receipts ? "Receipt" : "Info" }
        return component.isMeasured ? Format.bytes(component.allocatedSize) : "…"
    }

    private func accessibilityValue(selectable: Bool) -> String {
        var parts: [String] = []
        if component.url == nil {
            parts.append(component.kind == .receipts ? "package receipt" : "information only")
        } else if component.isMeasured {
            parts.append(Format.bytes(component.allocatedSize))
        }
        if component.risk == .review && selectable { parts.append("review before removing") }
        parts.append(selectable ? (model.isComponentSelected(component, of: app) ? "selected" : "not selected") : "locked")
        if let detail = component.detail { parts.append(detail) }
        return parts.joined(separator: ", ")
    }
}
