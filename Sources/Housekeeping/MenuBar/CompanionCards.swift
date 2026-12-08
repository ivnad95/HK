import HousekeepingCore
import SwiftUI

/// A card in the menu-bar window (`CompanionSurface`: an opaque-looking dark fill, never glass). The rim lights up
/// while the pointer is over it.
struct CompanionCard<Content: View>: View {
    var spacing: CGFloat = 12
    var padding: CGFloat = 14
    var cornerRadius: CGFloat = 18
    /// The hero card's corner glow.
    var glow: Color?
    /// Pro uses system Liquid Glass over the companion's opaque, appearance-safe backdrop.
    var liquid = false
    @ViewBuilder let content: () -> Content
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: spacing, content: content)
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(CompanionCardMaterial(liquid: liquid, cornerRadius: cornerRadius, glow: glow, lit: hovering))
            .onHover { inside in Motion.perform(reduceMotion, Motion.quick) { hovering = inside } }
    }
}

/// Icon tile, title and subtitle: the top line of a secondary card.
struct CompanionCardHeader<Trailing: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    /// M25: the subtitle is a working label ("Measuring…") until the first reading; a light sweeps it meanwhile.
    var working = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: Metrics.control) {
            IconTile(symbol: symbol, accent: tint, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(TypeScale.bodyStrong).foregroundStyle(CompanionInk.primary)
                    .lineLimit(1).accessibilityAddTraits(.isHeader)
                let subtitleText = Text(subtitle).font(TypeScale.caption).foregroundStyle(CompanionInk.muted).lineLimit(1)
                    .contentTransition(.opacity)
                if working { subtitleText.workingText() } else { subtitleText }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

// MARK: Trash

/// One compact row: size, count and Open Trash (no Empty Trash: that would be a permanent delete).
struct CompanionTrashCard: View {
    let trash: TrashStatus?
    /// Set when the "Trash is large" notification is on.
    let alertAbove: Int64?
    @Environment(AppModel.self) private var model
    @Environment(\.companionOpenCount) private var openCount

    var body: some View {
        let over = trash.map { trash in trash.isMeasured && alertAbove.map { trash.bytes > $0 } ?? false } ?? false
        let locked = trash?.state == .needsFullDiskAccess
        CompanionCard(spacing: Metrics.control, padding: 12) {
            CompanionCardHeader(symbol: "trash", tint: over || locked ? Palette.warning : CompanionTint.trash,
                                title: "\(TrashWording.name)", subtitle: subtitle, working: trash == nil) {
                if let trash, trash.isMeasured {
                    CountingBytes(bytes: trash.bytes)
                        .font(TypeScale.panelStat)
                        .foregroundStyle(over ? Palette.warning : CompanionInk.primary)
                        .id(openCount)
                }
                switch trash?.state {
                case .needsFullDiskAccess?:
                    Button("Allow…") { model.openFullDiskAccessSettings() }
                        .buttonStyle(CompanionPillButtonStyle(tint: Palette.warning))
                        .help("macOS protects the \(TrashWording.name). Opens System Settings › Privacy & Security › Full Disk Access.")
                        .accessibilityLabel("Allow Full Disk Access")
                        .accessibilityHint("Opens Privacy & Security, Full Disk Access, in System Settings")
                case .unavailable?:
                    EmptyView()
                default:
                    Button {
                        model.openTrash()
                    } label: {
                        Image(systemName: "arrow.up.forward.app").padding(.horizontal, -3)
                    }
                    .buttonStyle(CompanionPillButtonStyle())
                    .help("Open \(TrashWording.name) in Finder. Space returns once you empty it there.")
                    .accessibilityLabel("Open \(TrashWording.name)")
                }
            }
            if case .unavailable(let reason)? = trash?.state {
                Text("The \(TrashWording.name) can't be read: \(reason)").font(TypeScale.caption).foregroundStyle(Palette.warning)
            }
        }
    }

    private var subtitle: String {
        switch trash?.state {
        case nil: "Measuring…"
        case .measured?:
            trash.map { $0.items == 0 ? "Empty" : Format.items($0.items) + " · empty in Finder" } ?? ""
        case .needsFullDiskAccess?: "Needs Full Disk Access to measure"
        case .unavailable?: "Unavailable"
        }
    }
}

/// Keeps the original high-contrast card by default; Pro opts into the shared system glass implementation.
private struct CompanionCardMaterial: ViewModifier {
    let liquid: Bool
    let cornerRadius: CGFloat
    let glow: Color?
    let lit: Bool

    func body(content: Content) -> some View {
        if liquid {
            content.glassSurface(cornerRadius: cornerRadius, tint: glow, interactive: true)
        } else {
            content.companionSurface(cornerRadius: cornerRadius, glow: glow, lit: lit)
        }
    }
}
