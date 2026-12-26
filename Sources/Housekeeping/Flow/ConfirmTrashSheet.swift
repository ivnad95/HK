import HousekeepingCore
import SwiftUI

/// The one confirmation before anything moves: count, size and destination. M18 adds what the pre-check found:
/// open apps whose caches stay put unless they quit first, items that won't move and why, and shared bytes.
struct ConfirmTrashSheet: View {
    let flow: ModuleFlow
    let items: [ScanItem]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // A folder and something inside it are one item here, the way the move folds them, so the count and size
        // promised are what the move really covers.
        let folded = ScanItemFolding.outermost(items)
        let foldedIDs = Set(folded.map(\.id))
        let blocked = (flow.pendingCheck?.blocked ?? []).filter { foldedIDs.contains($0.item.id) }
        let working = (flow.pendingCheck?.working ?? []).filter { foldedIDs.contains($0.item.id) }
        let locked = blocked.filter { $0.block == .locked }
        let restorable = blocked.filter { $0.block == .needsOwnerWrite }
        let helperNeeded = blocked.contains { $0.block == .needsAdministrator(helperCanHelp: true) }
        // Items the pre-check says won't move (blocked, or in a project being worked on) stay out of the headline, so
        // the number promised is the number that can move. They're still listed below with the reason.
        let openIDs = Set((flow.pendingCheck?.openApps ?? []).map(\.bundleID))
        let openOwners = OpenOwners.heldBack(folded, openApps: openIDs)
        let wontMove = Set(blocked.map(\.item.id) + working.map(\.item.id) + openOwners.map(\.item.id))
        let movable = folded.filter { !wontMove.contains($0.id) }
        let total = movable.reduce(Int64(0)) { $0 + $1.allocatedSize }
        let heldBytes = folded.reduce(Int64(0)) { $0 + $1.allocatedSize } - total
        VStack(alignment: .leading, spacing: Metrics.header) {
            HStack(spacing: Metrics.gap) {
                IconTile(symbol: "trash", accent: Palette.amber, size: 48, prominent: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(flow.pendingCheck == nil ? "Checking what can move…" : movable.isEmpty ? "Nothing can move as is" : "Move up to \(Format.items(movable.count)) to the \(TrashWording.name)?")
                        .font(TypeScale.title)
                        .accessibilityAddTraits(.isHeader)
                    Text(flow.pendingCheck == nil ? "Permission and folder checks in progress" : wontMove.isEmpty
                         ? "\(Format.bytes(total)) estimated movable" : "\(Format.bytes(total)) estimated movable · \(Format.items(wontMove.count)) (\(Format.bytes(heldBytes))) held")
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .monospacedDigit()
                }
            }
            .staggeredAppear(0)
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.header) {
                    CategoryBreakdown(flow: flow, items: folded)
                .staggeredAppear(1)
            if let check = flow.pendingCheck {
                if !check.openApps.isEmpty { OpenAppsNote(flow: flow, apps: check.openApps) }
                if !working.isEmpty { WorkingNote(working: working) }
                if !locked.isEmpty {
                    recoverNote(symbol: "lock.open",
                                title: locked.count == 1 ? "1 item is locked" : "\(locked.count) items are locked",
                                detail: "Unlocking clears the lock on \(locked.count == 1 ? "it" : "them"), including nested locked files, and includes \(locked.count == 1 ? "it" : "them") with everything else.",
                                action: locked.count == 1 ? "Unlock and Move" : "Unlock All and Move") {
                        flow.requestTrash(items, unlockLocked: true, restoringAccess: flow.pendingRestoreAccess)
                    }
                }
                if !restorable.isEmpty {
                    recoverNote(symbol: "lock.rotation",
                                title: restorable.count == 1 ? "1 item needs write access restored" : "\(restorable.count) items need write access restored",
                                detail: "This account owns \(restorable.count == 1 ? "it" : "them"). Restoring access turns write permission back on, then the move can proceed.",
                                action: restorable.count == 1 ? "Restore access and Move" : "Restore access and Move All") {
                        flow.requestTrash(items, unlockLocked: flow.pendingUnlock, restoringAccess: true)
                    }
                }
                if helperNeeded {
                    recoverNote(symbol: "wrench.and.screwdriver",
                                title: "Some items need HouseKeeper's helper",
                                detail: "Turn on the helper in Settings to move administrator-owned items that are already on the helper's allow-list.",
                                action: "Turn on helper") {
                        model.showSettings("general")
                    }
                }
                if !blocked.isEmpty {
                    SkippedList(blocked: blocked)
                    if blocked.contains(where: { $0.block == .needsFullDiskAccess }) {
                        Button("Open Full Disk Access Settings") { model.openFullDiskAccessSettings() }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    Text("After granting access, unlocking files or restoring write permission, check the selection again before moving.")
                        .font(TypeScale.caption).foregroundStyle(Palette.secondary)
                    Button("Check Access Again") {
                        flow.requestTrash(items, unlockLocked: flow.pendingUnlock, restoringAccess: flow.pendingRestoreAccess)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                if check.sharedBytes > 0 {
                    Label("Up to \(Format.bytes(check.sharedBytes)) is shared with copies elsewhere, so emptying the \(TrashWording.name) frees less.",
                          systemImage: "link")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: Metrics.compact) {
                    WorkingSpinner()
                    Text("Checking what can move…").font(TypeScale.caption).foregroundStyle(Palette.secondary).workingText()
                }
            }
            Label("Items move to the \(TrashWording.name). Undo depends on the items, their original locations and recorded history still being available.",
                  systemImage: "arrow.uturn.backward.circle")
                .font(TypeScale.body)
                .foregroundStyle(Palette.mint)
                .fixedSize(horizontal: false, vertical: true)
                .staggeredAppear(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 360)
            HStack(spacing: Metrics.control) {
                if flow.quittingOwners {
                    WorkingSpinner()
                    Text("Waiting for apps to quit…").font(TypeScale.caption).foregroundStyle(Palette.secondary).workingText()
                }
                Spacer()
                Button("Cancel") { flow.cancelTrash(); dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Move to \(TrashWording.name)") { Haptic.beat(); flow.confirmTrash() } // M26 D3
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    // Cancel stays live while apps quit (M22 D14) and while the pre-check runs (M24: it brings
                    // the work-in-progress signals the hold-back needs; at most a few seconds).
                    .disabled(flow.quittingOwners || flow.pendingCheck == nil || movable.isEmpty)
                    .help(movable.isEmpty ? "Nothing is ready to move. Review the reasons above, or cancel." : "")
            }
            .staggeredAppear(3)
        }
        .sheetChrome() // M26 D1
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Confirm Move to \(TrashWording.name)")
    }

    private func recoverNote(symbol: String, title: String, detail: String, action: String, run: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: Metrics.inner) {
            Image(systemName: symbol)
                .font(TypeScale.columnTitle.weight(.regular))
                .foregroundStyle(Palette.warning)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text(title)
                    .font(TypeScale.body.weight(.semibold))
                Text(detail)
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action) {
                Haptic.beat()
                run()
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding(Metrics.inner)
        .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.warning.opacity(0.12)))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)
                .strokeBorder(Palette.warning.opacity(0.22), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct CategoryBreakdown: View {
    let flow: ModuleFlow
    let items: [ScanItem]

    var body: some View {
        let byCategory = Dictionary(grouping: items, by: \.category)
            .map { id, items in
                (title: flow.result?.categories.first { $0.id == id }?.info.title ?? id,
                 count: items.count, size: items.reduce(Int64(0)) { $0 + $1.allocatedSize })
            }
            .sorted { $0.size > $1.size }
        VStack(alignment: .leading, spacing: Metrics.inset) {
            SectionCaption("By category").padding(.leading, Metrics.tight)
            VStack(spacing: 0) {
                ForEach(byCategory.prefix(6), id: \.title) { row in
                    HStack(spacing: Metrics.control) {
                        Text(row.title).lineLimit(1)
                        Spacer()
                        Badge(text: Format.items(row.count))
                        Text(Format.bytes(row.size))
                            .font(TypeScale.bodyEmphasis)
                            .monospacedDigit()
                            .frame(width: 76, alignment: .trailing)
                    }
                    .font(TypeScale.body)
                    .padding(.horizontal, Metrics.inner)
                    .frame(minHeight: 32)
                    .accessibilityElement(children: .combine)
                }
                if byCategory.count > 6 {
                    Text("and \(byCategory.count - 6) more categories")
                        .font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Metrics.inner)
                        .padding(.vertical, Metrics.inset)
                }
            }
            .padding(.vertical, Metrics.tight)
            .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.panel))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("By category")
    }
}

/// M24: "2 items are in use right now": they stay in place. The reasons, one line each: a project being worked on,
/// or (M24b) a process that has the item open.
private struct WorkingNote: View {
    let working: [(item: ScanItem, reason: String)]

    static let shown = 4

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.inner) {
            Image(systemName: "hammer")
                .font(TypeScale.columnTitle.weight(.regular))
                .foregroundStyle(Palette.warning)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text(working.count == 1 ? "1 item is in use right now, so it stays in place"
                                        : "\(working.count) items are in use right now, so they stay in place")
                    .font(TypeScale.body.weight(.semibold))
                // The reason keeps its case: it may start with a command name ("uv has it open").
                ForEach(working.prefix(Self.shown), id: \.item.id) { held in
                    Text("\(held.item.title) · \(held.reason)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if working.count > Self.shown {
                    Text("and \(working.count - Self.shown) more")
                }
            }
            .font(TypeScale.caption)
            .foregroundStyle(Palette.secondary)
            Spacer(minLength: 8)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Cursor and Slack are open": their caches stay in place unless they quit first.
private struct OpenAppsNote: View {
    let flow: ModuleFlow
    let apps: [(bundleID: String, name: String)]

    var body: some View {
        let names = ListFormatter.localizedString(byJoining: apps.map(\.name))
        HStack(alignment: .top, spacing: Metrics.inner) {
            Image(systemName: "macwindow.badge.plus")
                .font(TypeScale.columnTitle.weight(.regular))
                .foregroundStyle(Palette.warning)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text("\(names) \(apps.count == 1 ? "is" : "are") open")
                    .font(TypeScale.body.weight(.semibold))
                Text(apps.count == 1
                     ? "Its caches stay in place unless it quits first. Quitting works like its own Quit command, so it can ask you to save."
                     : "Their caches stay in place unless they quit first. Quitting works like each app's own Quit command, so they can ask you to save.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(apps.count == 1 ? "Quit and Move" : "Quit All and Move") { Haptic.beat(); flow.quitOwnersThenConfirm() }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(flow.quittingOwners)
                .accessibilityHint("Asks \(names) to quit, then moves everything to the \(TrashWording.name)")
        }
        .padding(Metrics.inner)
        .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.warning.opacity(0.1)))
        .accessibilityElement(children: .contain)
    }
}

/// Items the pre-check expects to stay, grouped by reason. They are excluded from this move.
private struct SkippedList: View {
    let blocked: [(item: ScanItem, block: TrashBlock)]

    var body: some View {
        let byStepAndReason = Dictionary(grouping: blocked, by: { "\($0.block.nextStep)\u{1e}\($0.block.reason)" })
            .map { (key: $0.key, items: $0.value) }
            .sorted {
                if $0.items.count != $1.items.count { return $0.items.count > $1.items.count }
                return $0.key < $1.key
            }
        DisclosureGroup {
            VStack(alignment: .leading, spacing: Metrics.compact) {
                ForEach(byStepAndReason, id: \.key) { group in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.items[0].block.nextStep)
                            .font(TypeScale.captionStrong)
                            .foregroundStyle(Palette.warning)
                        Text(group.items.prefix(3).map(\.item.title).joined(separator: ", ")
                             + (group.items.count > 3 ? " and \(group.items.count - 3) more" : ""))
                            .font(TypeScale.caption).lineLimit(1).truncationMode(.middle)
                        Text(group.items[0].block.reason).font(TypeScale.fine).foregroundStyle(Palette.tertiary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Metrics.inset)
        } label: {
            Label("\(Format.items(blocked.count)) won't move", systemImage: "exclamationmark.triangle")
                .font(TypeScale.body)
        }
        .foregroundStyle(Palette.warning)
    }
}
