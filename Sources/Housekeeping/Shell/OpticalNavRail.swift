import HousekeepingCore
import SwiftUI

enum NavCluster: String, CaseIterable, Identifiable {
    case workspace = "Workspace"
    case care = "System Care"
    case studio = "Studio & Tools"

    var id: String { rawValue }
}

enum NavItem: Hashable, Identifiable {
    case home
    case module(ModuleID)
    case utilities
    case history
    case settings

    var id: Self { self }

    var destination: ShellDestination {
        switch self {
        case .home: .home
        case .module(let id): .module(id)
        case .utilities: .utilities
        case .history: .history
        case .settings: .settings
        }
    }

    var title: String { destination.title }

    var symbol: String {
        switch self {
        case .home: "house"
        case .utilities: "wrench.and.screwdriver"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape"
        case .module(.smartCare): "desktopcomputer"
        case .module(.spaceLens): "square.stack.3d.up"
        case .module(.myClutter): "folder"
        case .module(.cleanup): "trash"
        case .module(.performance): "waveform.path.ecg"
        case .module(.applications): "app.badge"
        case .module(.protection): "checkmark.shield"
        }
    }

    var accent: Color {
        switch self {
        case .home: Palette.freeAction
        case .utilities: Palette.freeAction
        case .history: Palette.mint
        case .settings: Palette.turquoise
        case .module(let id): ModuleStyle.of(id).accent
        }
    }

    static let mainItems: [NavItem] = [
        .home,
        .module(.smartCare),
        .module(.spaceLens),
        .module(.myClutter),
        .module(.applications),
        .module(.performance),
        .module(.protection),
        .module(.cleanup),
        .utilities,
        .history,
    ]
}

/// Sleek translucent navigation rail matching the reference sidebar:
/// clean SF Symbol icons (no square icon boxes), glowing coral capsule on the active destination,
/// and liquid-pull hover capsules when compacted.
struct OpticalNavRail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Namespace private var selectionLens
    let collapsed: Bool

    @State private var hovered: SidebarTarget?
    @State private var hoverExit: Task<Void, Never>?
    @State private var disk = DiskGauge()
    @State private var keyMonitor: Any?

    static let compactWidth: CGFloat = 68
    static let expandedWidth: CGFloat = 216

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            brandHeader
                .padding(.bottom, 8)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(NavItem.mainItems) { item in
                        navRow(item)
                    }
                }
            }

            Divider()
                .overlay(Palette.cream.opacity(0.14))
                .padding(.vertical, 6)

            navRow(.settings)

            Spacer(minLength: 4)
            railFooter
        }
        .padding(.horizontal, collapsed ? 8 : 12)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(width: collapsed ? Self.compactWidth : Self.expandedWidth)
        .frame(maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Palette.backgroundInk.opacity(opaque ? 0.94 : 0.36))
                .overlay {
                    if !opaque {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(LinearGradient(
                                colors: [Palette.auroraCoral.opacity(0.10), .clear, Palette.auroraWarm.opacity(0.16)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Palette.cream.opacity(0.14), lineWidth: 0.75)
                }
        }
        .elevated(.raised)
        .focusEffectDisabled(!model.keyboardNavigated)
        .onAppear(perform: watchForKeyboardNavigation)
        .onChange(of: model.keyboardNavigated) { stopWatchingForKeyboardNavigation() }
        .onDisappear {
            hoverExit?.cancel()
            hoverExit = nil
            stopWatchingForKeyboardNavigation()
        }
        .overlayPreferenceValue(NavAnchors.self) { anchors in hoverTooltip(anchors) }
        .onChange(of: collapsed) {
            if hovered != .toggle { hovered = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigation Rail")
    }

    // MARK: Brand

    private var brandHeader: some View {
        Button {
            Motion.perform(reduceMotion) { model.showHome() }
        } label: {
            HStack(spacing: 10) {
                BrandMark(side: 32)
                if !collapsed {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("HouseKeeper")
                            .font(TypeScale.headline)
                            .foregroundStyle(Palette.cream)
                        Text("Mac Care & Optimisation")
                            .font(TypeScale.footnote)
                            .foregroundStyle(Palette.tertiary)
                    }
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .transition(reduceMotion ? .identity : .sidebarText)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 38, alignment: collapsed ? .center : .leading)
            .padding(.horizontal, collapsed ? 0 : 4)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("HouseKeeper Home")
    }

    // MARK: Rows

    private func navRow(_ item: NavItem) -> some View {
        let selected = isSelected(item)
        let badge = badgeText(for: item)
        let target = target(for: item)

        return OpticalNavRow(
            item: item,
            collapsed: collapsed,
            selected: selected,
            badge: badge,
            selection: selectionLens,
            onHover: { hover(target, $0) }
        ) {
            Motion.perform(reduceMotion, Motion.module) {
                model.navigate(to: item.destination)
            }
        }
        .navAnchor(target)
    }

    private func isSelected(_ item: NavItem) -> Bool {
        switch item {
        case .home:
            model.showingHome && !model.showingUtilities && !model.showingHistory && !model.showingSettings
        case .utilities:
            model.showingUtilities
        case .history:
            model.showingHistory
        case .settings:
            model.showingSettings
        case .module(let id):
            !model.showingHome && !model.showingUtilities && !model.showingHistory && !model.showingSettings
                && model.selectedModule == id
        }
    }

    private func badgeText(for item: NavItem) -> String? {
        if case .module(let id) = item { return model.moduleBadges[id] }
        return nil
    }

    private func target(for item: NavItem) -> SidebarTarget {
        switch item {
        case .home: .home
        case .utilities: .utilities
        case .history: .history
        case .settings: .settings
        case .module(let id): .module(id)
        }
    }

    // MARK: Footer

    private var railFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            SidebarDiskIndicator(gauge: disk, collapsed: collapsed) { hover(.disk, $0) }
                .navAnchor(.disk)

            SidebarToggle(collapsed: collapsed, onHover: { hover(.toggle, $0) }) {
                model.setSidebarExpanded(collapsed)
            }
            .navAnchor(.toggle)
        }
    }

    // MARK: Liquid-Pull Hover Tooltip

    private var labelTarget: SidebarTarget? {
#if HOUSEKEEPER_DEV
        SidebarAutopilot.hover ?? hovered
#else
        hovered
#endif
    }

    private func hoverTooltip(_ anchors: [SidebarTarget: Anchor<CGRect>]) -> some View {
        GeometryReader { proxy in
            if collapsed, let target = labelTarget, let anchor = anchors[target] {
                let row = proxy[anchor]
                let tint = accent(of: target) ?? Palette.freeAction
                HStack(spacing: 8) {
                    Text(title(of: target))
                        .font(TypeScale.bodyStrong)
                        .foregroundStyle(Palette.cream)
                    if let detail = detail(of: target) {
                        Text(detail)
                            .font(TypeScale.captionStrong)
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(tint))
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 36)
                .fixedSize()
                .sculptedCapsule(tint: Palette.backgroundInk.opacity(0.86), elevation: .floating)
                .overlay(Capsule().strokeBorder(tint.opacity(0.65), lineWidth: 1))
                .offset(x: proxy.size.width + 6, y: row.midY - 18)
                .transition(reduceMotion ? .identity : .asymmetric(
                    insertion: .scale(scale: 0.72, anchor: .leading).combined(with: .opacity),
                    removal: .scale(scale: 0.85, anchor: .leading).combined(with: .opacity)
                ))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func hover(_ target: SidebarTarget, _ inside: Bool) {
        if inside {
            hoverExit?.cancel()
            Motion.perform(reduceMotion, hovered == nil ? Motion.quick : Motion.magneticHover) { hovered = target }
        } else if hovered == target {
            hoverExit?.cancel()
            hoverExit = Task {
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled, hovered == target else { return }
                Motion.perform(reduceMotion, Motion.quick) { hovered = nil }
            }
        }
    }

    private func title(of target: SidebarTarget) -> String {
        switch target {
        case .home: "Home"
        case .utilities: "Utilities"
        case .module(let module): ModuleStyle.of(module).title
        case .history: "Recovery Centre"
        case .settings: "Settings"
        case .toggle: collapsed ? "Expand rail" : "Compact rail"
        case .disk: disk.freeText ?? "Startup disk"
        }
    }

    private func detail(of target: SidebarTarget) -> String? {
        switch target {
        case .module(let module): model.moduleBadges[module]
        case .toggle: "⌃⌘S"
        case .disk: disk.totalText
        case .home, .utilities, .history, .settings: nil
        }
    }

    private func accent(of target: SidebarTarget) -> Color? {
        switch target {
        case .home: Palette.freeAction
        case .utilities: Palette.freeAction
        case .module(let module): ModuleStyle.of(module).accent
        default: nil
        }
    }

    private func watchForKeyboardNavigation() {
        guard keyMonitor == nil, !model.keyboardNavigated else { return }
        let model = model
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let key = event.specialKey, Self.navigationKeys.contains(key) {
                MainActor.assumeIsolated { model.keyboardNavigated = true }
            }
            return event
        }
    }

    private func stopWatchingForKeyboardNavigation() {
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = nil
    }

    private static let navigationKeys: [NSEvent.SpecialKey] = [.tab, .backTab, .upArrow, .downArrow, .leftArrow, .rightArrow]
}

private struct OpticalNavRow: View {
    let item: NavItem
    let collapsed: Bool
    let selected: Bool
    let badge: String?
    let selection: Namespace.ID
    let onHover: (Bool) -> Void
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let accent = Palette.freeAction
        let highContrast = contrast == .increased
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: item.symbol)
                    .font(.system(size: 15, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected || hovering || highContrast ? Palette.cream : Palette.secondary)
                    .frame(width: 22, height: 22)
                    .scaleEffect(hovering && !reduceMotion ? 1.08 : 1)
                    .overlay(alignment: .topTrailing) {
                        if collapsed && badge != nil {
                            Circle()
                                .fill(accent)
                                .frame(width: 6, height: 6)
                                .offset(x: 2, y: -2)
                        }
                    }

                if !collapsed {
                    Text(item.title)
                        .font(TypeScale.body.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected || hovering || highContrast ? Palette.cream : Palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .transition(reduceMotion ? .identity : .sidebarText)
                    Spacer(minLength: 2)
                    if let badge {
                        Badge(text: badge, tint: selected ? accent : Palette.cream)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .padding(.horizontal, collapsed ? 0 : 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: collapsed ? .center : .leading)
            .background {
                if selected {
                    let capsule = Capsule(style: .continuous)
                    capsule
                        .fill(LinearGradient(
                            colors: [accent.opacity(0.62), accent.opacity(0.28)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .overlay(
                            capsule.strokeBorder(
                                highContrast
                                    ? AnyShapeStyle(Palette.cream.opacity(0.95))
                                    : AnyShapeStyle(LinearGradient(
                                        colors: [.white.opacity(0.65), accent.opacity(0.45), .white.opacity(0.14)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )),
                                lineWidth: highContrast ? 1.6 : 1
                            )
                        )
                        .shadow(color: accent.opacity(0.28), radius: 8, y: 2)
                        .matchedGeometryEffect(id: "nav.lens", in: selection)
                }
            }
            .animation(reduceMotion ? nil : Motion.magneticHover, value: hovering)
            .animation(reduceMotion ? nil : Motion.snappy, value: selected)
            .pressable(in: Capsule(style: .continuous), lift: false, onHover: { inside in
                hovering = inside
                onHover(inside)
            })
            .contentShape(.focusEffect, Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityValue(badge.map { "Last result \($0)" } ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct NavAnchors: PreferenceKey {
    static var defaultValue: [SidebarTarget: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [SidebarTarget: Anchor<CGRect>], nextValue: () -> [SidebarTarget: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    func navAnchor(_ target: SidebarTarget) -> some View {
        anchorPreference(key: NavAnchors.self, value: .bounds) { [target: $0] }
    }
}
