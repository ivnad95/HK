import HousekeepingCore
import SwiftUI

/// The sidebar's handle on the shared disk reading (`AppModel.diskSpace`, M14D). `Sidebar` keeps one in its state and
/// reads `freeText` and `totalText` for the ring's hover label; the indicator attaches the shared model as it appears.
@MainActor @Observable
final class DiskGauge {
    var space: DiskSpaceModel?

    /// The hover label's title: "58.4 GB free".
    var freeText: String? { space?.freeText }

    /// The hover label's detail. Moving to the Trash frees nothing until it's emptied, so the Trash comes first:
    /// "+1.2 GB · 12.3 GB in the Trash, empty it to free the space"; otherwise the disk size, "of 494.4 GB".
    var totalText: String? {
        guard let space, space.disk != nil else { return nil }
        let parts = [space.blip?.text, space.trashNote ?? space.totalText]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

/// A thin ring (space used) with the free space to one decimal ("58.4 GB free"), the disk size and, when it holds
/// something, the Trash. A change of 50 MB or more shows briefly as "+1.2 GB". Only the ring (and the change) while
/// the sidebar shows icons; the hover label has the rest.
struct SidebarDiskIndicator: View {
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion
    /// M25: counts the times Finder left the Trash empty; each one pings the ring once.
    @State private var bursts = 0
    let gauge: DiskGauge
    let collapsed: Bool
    let onHover: (Bool) -> Void
    var body: some View {
        @Bindable var model = model
        let space = model.diskSpace
        HStack(spacing: Metrics.control) {
            ring(space)
                .frame(width: 22, height: 22)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Startup disk")
                .accessibilityValue(space.explanation)
                .accessibilityActions {
                    // Collapsed, there's no Trash button to reach: the action lives on the ring (M24).
                    if collapsed, let trash = trashLine(space) {
                        Button(trash.locked ? "Allow Full Disk Access" : "Empty the \(TrashWording.name)…") {
                            if trash.locked { model.openFullDiskAccessSettings() } else { model.showingEmptyTrash = true }
                        }
                    }
                }
                .overlay(alignment: .bottom) {
                    if collapsed, let blip = space.blip {
                        DiskChangeBadge(blip: blip, compact: true)
                            .offset(y: 9)
                            .transition(reduceMotion ? .opacity : .diskBlip)
                    }
                }
                .frame(width: 24)
            if !collapsed {
                details(space)
                    .transition(reduceMotion ? .identity : .sidebarText)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, collapsed ? 0 : 10)
        .padding(.vertical, Metrics.inset)
        .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
        .contentShape(Rectangle())
        .onHover(perform: onHover)
        .help(collapsed ? "" : space.explanation)
        .animation(reduceMotion ? nil : Motion.snappy, value: space.blip)
        .animation(reduceMotion ? nil : Motion.spring, value: space.trashNote)
        .animation(reduceMotion ? nil : Motion.snappy, value: space.emptying)
        .onAppear { gauge.space = space }
        .sheet(isPresented: $model.showingEmptyTrash) { // M24: the Trash line's confirm
            if let trash = model.diskSpace.trash { EmptyTrashSheet(trash: trash) }
        }
        .reportsDiskSpaceVisibility(space, as: "sidebar")
        // M24: a container, not one element: the ring speaks for the disk, the Trash line is a real button.
        .accessibilityElement(children: .contain)
    }

    private func details(_ space: DiskSpaceModel) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                if let disk = space.disk {
                    RollingDiskBytes(bytes: disk.available, suffix: " free")
                } else {
                    Text("Checking disk…")
                }
                if let blip = space.blip {
                    DiskChangeBadge(blip: blip, compact: true).transition(reduceMotion ? .opacity : .diskBlip)
                }
            }
            .font(TypeScale.label)
            .foregroundStyle(Palette.cream.opacity(0.9))
            .accessibilityHidden(true) // the ring's value says it
            if let total = space.totalText {
                Text(total).font(TypeScale.footnote).foregroundStyle(Palette.tertiary).monospacedDigit()
                    .accessibilityHidden(true)
            }
            if let trash = trashLine(space) {
                // M24: a button. Measured: empties the Trash after a confirm; locked: opens Full Disk Access.
                // M25: while Finder empties it, a working label takes the button's place and the symbol opens
                // (trash.fill → trash); the ring's comet and the menu-bar icon carry the rest, so no spinner here.
                // The symbol is decoration: the label is the one element, so the Trash button stays a direct sibling
                // of the ring (no extra group around it).
                HStack(spacing: Metrics.tight) {
                    Image(systemName: space.emptying ? "trash" : trash.symbol)
                        .imageScale(.small)
                        .foregroundStyle(trash.locked ? Palette.warning : Palette.secondary)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .accessibilityHidden(true)
                    if space.emptying {
                        Text("Finder is emptying the \(TrashWording.name)…").workingText()
                            .foregroundStyle(Palette.secondary)
                            .accessibilityLabel("Finder is emptying the \(TrashWording.name)")
                    } else {
                        Button {
                            if trash.locked { model.openFullDiskAccessSettings() } else { model.showingEmptyTrash = true }
                        } label: {
                            if trash.locked {
                                Text(trash.text)
                            } else {
                                RollingDiskBytes(bytes: trash.bytes, suffix: " in the \(TrashWording.name)")
                            }
                        }
                        .buttonStyle(SidebarTrashLinkStyle(ink: trash.locked ? Palette.warning : Palette.secondary))
                        .help(trash.locked ? "Allow HouseKeeper in Full Disk Access to measure the \(TrashWording.name)"
                                           : "Empty the \(TrashWording.name) on every disk (asks first)")
                        .accessibilityLabel(trash.locked ? "\(TrashWording.name) needs access" : "Empty the \(TrashWording.name), " + trash.text)
                        .accessibilityHint(trash.locked ? "Opens System Settings" : "Asks before Finder empties it")
                    }
                }
                .font(TypeScale.footnote.weight(.medium))
                .monospacedDigit()
                .transition(.opacity)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    /// Short, for the narrow sidebar: "12.3 GB in the Trash" (click: empty it) / "Trash needs access". The tooltip
    /// and the hover label say the rest.
    private func trashLine(_ space: DiskSpaceModel) -> (text: String, symbol: String, bytes: Int64, locked: Bool)? {
        guard let trash = space.trash else { return nil }
        switch trash.state {
        case .measured:
            guard trash.items > 0, trash.bytes > 0 else { return nil }
            return (DiskSpaceFormat.bytes(trash.bytes) + " in the \(TrashWording.name)", "trash.fill", trash.bytes, false)
        case .needsFullDiskAccess:
#if APP_STORE
            return nil
#else
            return ("\(TrashWording.name) needs access", "lock", 0, true)
#endif
        case .unavailable:
            return nil
        }
    }

    private func ring(_ space: DiskSpaceModel) -> some View {
        // The shared rule: an unknown reading draws an empty ring instead of a full one (a full ring would claim the
        // disk is full when nothing was measured).
        let fraction = DiskSpaceFormat.usedRingFraction(space.disk)
        let tint = space.isLow ? Palette.warning : Palette.mint
        return ZStack {
            if bursts > 0 { // M25: one ping when Finder leaves the Trash empty; still afterwards
                BurstRing(color: Palette.mint).padding(-3).id(bursts)
            }
            if model.activity != nil { // M25: scanning, cleaning or emptying somewhere in the app
                CometRing(color: Palette.accentCyan, lineWidth: 1.5, period: 1.6)
                    .padding(-4)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
            Circle().stroke(Palette.cream.opacity(0.12), lineWidth: 3)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(LinearGradient(colors: [tint, tint.opacity(0.65)], startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.45), radius: 3)
                .animation(reduceMotion ? nil : Motion.chart, value: fraction)
            Image(systemName: "internaldrive")
                .font(TypeScale.badge)
                .foregroundStyle(Palette.secondary)
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: model.activity != nil)
        .onChange(of: space.emptying) { was, now in
            if was, !now, space.trash.map({ $0.isMeasured && $0.items == 0 }) ?? false { bursts += 1 }
        }
    }
}

/// The sidebar's Trash line as a quiet link: `ink` at rest, cream under the pointer, no extra padding so the
/// details block keeps its height (M24).
private struct SidebarTrashLinkStyle: ButtonStyle {
    let ink: Color
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(hovering ? Palette.cream : ink)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .onHover { inside in Motion.perform(reduceMotion, Motion.quick) { hovering = inside } }
    }
}
