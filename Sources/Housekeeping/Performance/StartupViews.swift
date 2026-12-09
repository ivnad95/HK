import Darwin
import HousekeepingCore
import SwiftUI

/// Background items: launch agents and daemons, flagged ones first. Disable, enable and Move to Trash live on the rows.
struct BackgroundItemsCard: View {
    @Bindable var model: PerformanceModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let report = model.report?.launchItems
        let denied = !(report?.deniedFolders.isEmpty ?? true)
        let flagged = model.launchItems.filter(\.isFlagged).count
        let hidden = report?.hiddenAppleCount ?? 0
        M5SectionCard(id: PerformanceModel.Section.backgroundItems.rawValue, title: "Background Items",
                      detail: flagged > 0 ? "\(Format.items(model.launchItems.count)) · \(flagged) flagged" : Format.items(model.launchItems.count),
                      note: "Agents and daemons that apps and tools installed. Apple's own are never listed"
                          + (hidden > 0 ? " (\(hidden) hidden)." : "."),
                      badge: flagged > 0 ? ("exclamationmark.shield.fill", Palette.warning, "unsigned or suspicious items flagged") : nil) {
            EmptyView()
        } content: {
            if let note = report?.statusNote {
                Banner(symbol: "exclamationmark.triangle", text: note, tint: Palette.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let message = model.launchMessage {
                PaneResultBanner(symbol: message.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                                 tint: message.isError ? Palette.warning : Palette.mint, text: message.text,
                                 undo: model.lastRemoval == nil ? nil : { model.undoLastRemoval() },
                                 undoing: model.undoing,
                                 failure: message.isError ? model.errorCount : nil,
                                 dismiss: { model.launchMessage = nil })
            }
            if model.launchItems.isEmpty && denied {
                M5FullDiskAccessState(message: "macOS kept some launch folders private, so background items may be missing here. "
                                          + "Allow HouseKeeper under Full Disk Access, then check again.")
            } else if model.launchItems.isEmpty {
                M5EmptyState(symbol: "checkmark.seal", tint: Palette.mint, title: "No background items", count: "0 items",
                             message: "Nothing from other apps starts in the background on this Mac. Apple's own items are never listed.")
            } else {
                list
                Label("Flagged items are unsigned or named like Apple's. That isn't proof of harm, but check that you recognise them.",
                      systemImage: "exclamationmark.shield")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: model.launchMessage)
        .animation(reduceMotion ? nil : Motion.snappy, value: model.undoing)
        .sheet(item: $model.pendingLaunchAction) { pending in LaunchActionSheet(model: model, pending: pending) }
    }

    private var list: some View {
        let flagged = model.launchItems.filter(\.isFlagged)
        let others = model.launchItems.filter { !$0.isFlagged }
        // Lazy: each row carries a menu, a context menu and a tooltip; the section ids the scroll targets are
        // the cards', not the rows' (M26 P22).
        return LazyVStack(alignment: .leading, spacing: 2) {
            if !flagged.isEmpty {
                caption("Flagged", count: flagged.count, tint: Palette.warning)
                ForEach(flagged) { LaunchItemRow(model: model, item: $0) }
            }
            if !others.isEmpty {
                caption(flagged.isEmpty ? "Background items" : "Other items", count: others.count, tint: Palette.cream)
                    .padding(.top, flagged.isEmpty ? 0 : 8)
                ForEach(others) { LaunchItemRow(model: model, item: $0) }
            }
        }
    }

    private func caption(_ text: String, count: Int, tint: Color) -> some View {
        HStack(spacing: 6) {
            SectionCaption(text)
            Badge(text: "\(count)", tint: tint)
        }
        .padding(.leading, 10)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One launch agent or daemon: label, its app and program, one chip (the reason it's flagged, else who signed it).
/// Disable/Enable appears under the pointer; it and the rest are always in the "…" menu, the context menu and
/// the VoiceOver actions.
private struct LaunchItemRow: View {
    let model: PerformanceModel
    let item: LaunchItem
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let accent = ModuleStyle.of(.performance).accent
        // The program text and the detail list once per row; they feed the subtitle, the tooltip and VoiceOver (M26 P22).
        let target = targetText
        let detailText = details(target: target)
        ListRow(title: item.ownerName ?? item.label, subtitle: subtitle(target: target),
                icon: .tile(item.isFlagged ? "exclamationmark.shield.fill" : "gearshape.2",
                            item.isFlagged ? Palette.warning : accent),
                iconSize: 30, accent: accent, minHeight: 50, titleTruncation: .middle, titleSymbol: stateSymbol) {
            EmptyView()
        } trailing: {
            HStack(spacing: 6) {
                if let action = toggleAction, model.busyItem != item.id {
                    // Shown under the pointer; it keeps its room at rest so the chip never moves.
                    Button(action == .enable ? "Enable" : "Disable") { model.request(action, item) }
                        .buttonStyle(SecondaryButtonStyle())
                        .opacity(hovering ? 1 : 0)
                        .allowsHitTesting(hovering)
                }
                chip
                Group {
                    if model.busyItem == item.id {
                        WorkingSpinner(size: 18).frame(width: 30).transition(.opacity)
                    } else {
                        moreMenu.transition(.opacity)
                    }
                }
            }
        }
        .onHover { inside in Motion.perform(reduceMotion, Motion.quick) { hovering = inside } }
        .help(detailText.joined(separator: " · "))
        .contextMenu { menuItems }
        // One element per item; the buttons and the "…" menu become actions.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.ownerName ?? item.label)
        .accessibilityValue(([item.isFlagged ? "flagged" : nil].compactMap { $0 } + detailText).joined(separator: ", "))
        .accessibilityActions { menuItems }
    }

    private func subtitle(target: String) -> String {
        // The app first, its raw label second (M22 P2-9); with no known app the label is the title.
        [item.ownerName == nil ? nil : item.label, target].compactMap { $0 }.joined(separator: " · ")
    }

    /// Everything the row knows, for the tooltip and VoiceOver.
    private func details(target: String) -> [String] {
        var parts = [item.kind.title, signingText]
        if item.usesAppleStyleName { parts.append("Named like Apple's (\(item.label)) but not signed by Apple") }
        if let state = stateSymbol { parts.append(state.label) }
        if item.runAtLoad || item.keepAlive { parts.append(item.keepAlive ? "Kept alive" : "Starts at login") }
        if item.ownerName != nil { parts.append(item.label) } // the title is the app; the raw label is here
        parts.append(target)
        return parts
    }

    private var stateSymbol: (name: String, color: Color, label: String)? {
        if item.isDisabled { return ("pause.circle", Palette.tertiary, "Off") }
        if let pid = item.pid { return ("play.circle.fill", Palette.mint, "Running, process \(pid)") }
        if item.isLoaded { return ("circle.dashed", Palette.mint, "Loaded") }
        return nil
    }

    private var targetText: String {
        // Paths come from the plist as written (real paths), so show the real home as ~.
        let base: String = switch item.target {
        case .binary(let path): Format.path(path, roots: .system)
        case .script(let interpreter, let script):
            "\(Format.path(script, roots: .system))  (run by \((interpreter as NSString).lastPathComponent))"
        case .inline(let interpreter): "Inline command run by \(interpreter)"
        case .insideApp(let relative): "Inside its app: \(relative)"
        case .none: item.problem ?? "No program set"
        }
        return item.target.checkedPath != nil && !item.targetExists ? base + "  — missing" : base
    }

    /// The one chip: an Apple-style name first (it's the stronger hint), otherwise who signed it.
    @ViewBuilder private var chip: some View {
        if item.usesAppleStyleName {
            Chip(text: "Named like Apple's", symbol: "questionmark.diamond", tint: Palette.warning)
        } else {
            Chip(text: signingText, symbol: signingSymbol,
                 tint: item.isUnsigned ? Palette.warning : (signingIsGood ? Palette.mint : Palette.secondary))
        }
    }

    private var signingIsGood: Bool { if case .developer = item.signing { true } else { false } }

    private var signingText: String {
        if case .none = item.target { return "Nothing to run" }
        if case .insideApp = item.target { return "Managed by its app" }
        return switch item.signing {
        case .developer(let team, let name): name ?? team ?? "Signed"
        case .adHoc: "Self-signed"
        case .unsigned: "No developer signature"
        case .invalid: "Signature not valid"
        case .missing: "Program missing"
        case .unreadable: "Can't check signature"
        case .notApplicable: "Script, can't be signed"
        case .apple: "Apple"
        }
    }

    private var signingSymbol: String {
        if !item.isUnsigned, item.target.checkedPath == nil { return "minus.circle" }
        return switch item.signing {
        case .developer: "checkmark.seal"
        case .missing: "questionmark.folder"
        case .unreadable: "lock"
        default: "exclamationmark.triangle"
        }
    }

    private var toggleAction: LaunchItemAction? {
        if LaunchItemActions.isAvailable(.enable, for: item) { return .enable }
        if LaunchItemActions.isAvailable(.disable, for: item) { return .disable }
        return nil
    }

    private var moreMenu: some View {
        Menu { menuItems } label: {
            Image(systemName: "ellipsis.circle").font(TypeScale.lead)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 30)
        .help("More actions")
    }

    @ViewBuilder private var menuItems: some View {
        if let action = toggleAction {
            Button(action == .enable ? "Enable…" : "Disable…") { model.request(action, item) }
        }
        Button("Move to \(TrashWording.name)…") { model.request(.remove, item) }
            .disabled(!LaunchItemActions.isAvailable(.remove, for: item))
        Divider()
        Button("Reveal Plist in Finder") { model.reveal(item.plistURL) }
        if let path = item.target.checkedPath, item.targetExists {
            Button("Reveal Program in Finder") { model.reveal(model.roots.mapped(path)) }
        }
    }
}

private struct LaunchActionSheet: View {
    let model: PerformanceModel
    let pending: PerformanceModel.PendingLaunchAction

    var body: some View {
        let item = pending.item
        let (title, message, confirm): (String, String, String) = switch pending.action {
        case .disable: ("Disable \(item.label)?",
                        "Stops it now and keeps it from starting again. The file stays, so you can enable it later.", "Disable")
        case .enable: ("Enable \(item.label)?", "Lets it start again at the next login or restart.", "Enable")
        case .remove: ("Move \(item.label) to the \(TrashWording.name)?",
                       "Stops it now and moves \(item.plistURL.lastPathComponent) to the \(TrashWording.name). Undo puts it back.", "Move to \(TrashWording.name)")
        }
        SystemStepConfirmSheet(
            title: title, message: message,
            warnings: item.kind == .daemon ? ["System daemons run for every user. Make sure you know what this one does."] : [],
            steps: LaunchItemActions.steps(pending.action, for: item, uid: getuid()),
            confirmTitle: confirm,
            onConfirm: { model.perform(pending, UserConfirmation()) },
            onCancel: { model.pendingLaunchAction = nil })
    }
}
