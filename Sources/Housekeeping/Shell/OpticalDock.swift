import AppKit
import HousekeepingCore
import SwiftUI

/// HouseKeeper's Signature Magnetic Liquid Glass Dock positioned at the bottom center of the window.
/// Features continuous Gaussian magnification (`DockMath`), smooth vertical emergence out of sculpted translucent
/// glass, a sliding active-workspace optical lens, directional pointer refraction, floating tooltips, context menus,
/// optional auto-hide, keyboard navigation, and VoiceOver support.
struct OpticalDock: View {
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var activeLens

    let availableWidth: CGFloat
    var isWorkActive: Bool = false
    var isSearchOpen: Bool = false
    let onOpenSearch: () -> Void

    @State private var pointerX: CGFloat?
    @State private var hoveredIndex: Int?
    @State private var hoveringReveal = false
    @State private var suppressTooltipDelay = false
    @State private var hoverExitTask: Task<Void, Never>?
    @State private var keyMonitor: Any?

    private static let allItems: [NavItem] = NavItem.mainItems + [.settings]
    private static let compactPrimaryItems: [NavItem] = [
        .home, .module(.smartCare), .module(.spaceLens), .module(.cleanup), .utilities
    ]
    private static let compactOverflowItems: [NavItem] = [
        .module(.myClutter), .module(.applications), .module(.performance), .module(.protection), .history, .settings
    ]

    private var useCompactOverflow: Bool { availableWidth < 780 }
    private var visibleItems: [NavItem] { useCompactOverflow ? Self.compactPrimaryItems : Self.allItems }
    private var baseSize: CGFloat { availableWidth < 920 ? 34 : 40 }
    private var slotWidth: CGFloat { availableWidth < 920 ? 42 : 48 }
    private var isOpaque: Bool { opaque || GlassSupport.forceOpaque }
    private var isHighContrast: Bool { contrast == .increased || GlassSupport.forceHighContrast }
    private static let spacing: CGFloat = 11
    // Restrained magnification: a lens that lifts neighbours without covering them or the labels.
    private static let maxScale: CGFloat = 1.38
    private static let sigma: CGFloat = 78
    private static let maxLift: CGFloat = 10

    private var shouldRetract: Bool {
        model.sidebarCollapsedByUser || isWorkActive || isSearchOpen
    }

    private var isAutoHidden: Bool {
        shouldRetract && !hoveringReveal && pointerX == nil
    }

    var body: some View {
        let items = visibleItems
        let liveActive = !reduceMotion && NSApp.isActive
        var effectivePointerX = liveActive ? pointerX : nil
        var effectiveHoveredIndex = liveActive ? hoveredIndex : nil
        #if HOUSEKEEPER_DEV
        if !reduceMotion, pointerX == nil, let idx = SidebarAutopilot.dockHoverIndex, items.indices.contains(idx) {
            effectivePointerX = CGFloat(idx) * (slotWidth + Self.spacing) + slotWidth * 0.5
            effectiveHoveredIndex = idx
        }
        #endif
        let layout = DockMath.layout(
            count: items.count,
            baseSize: slotWidth,
            spacing: Self.spacing,
            pointerX: effectivePointerX,
            sigma: Self.sigma,
            maxScale: Self.maxScale
        )

        return ZStack(alignment: .bottom) {
            if shouldRetract {
                Color.clear
                    .frame(width: min(max(360, availableWidth * 0.5), 620), height: 34)
                    .contentShape(Rectangle())
                    .overlay(alignment: .bottom) {
                        if isAutoHidden {
                            Capsule()
                                .fill(.white.opacity(0.32))
                                .frame(width: 68, height: 4)
                                .padding(.bottom, 5)
                                .transition(.opacity)
                        }
                    }
                    .onHover { hoveringReveal = $0 }
            }

            HStack(alignment: .bottom, spacing: 10) {
                Group {
                    if GlassSupport.isLiquid, #available(macOS 26.0, *) {
                        GlassMorphContainer(spacing: 20, namespace: activeLens) {
                            dockButtons(items: items, layout: layout, effectiveHoveredIndex: effectiveHoveredIndex)
                        }
                    } else {
                        dockButtons(items: items, layout: layout, effectiveHoveredIndex: effectiveHoveredIndex)
                    }
                }

                dividerBar

                if useCompactOverflow {
                    overflowMenuButton
                }

                searchDockButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 9)
            .padding(.bottom, 7)
            .background {
                dockGlassPlate
            }
            .offset(y: isAutoHidden ? 98 : 0)
            .opacity(isAutoHidden ? 0.01 : 1)
            .allowsHitTesting(!isAutoHidden)
            .accessibilityHidden(isAutoHidden)
            .animation(reduceMotion ? nil : Motion.spring, value: isAutoHidden)
            .onHover { hoveringReveal = $0 }
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .bottom)
        .focusEffectDisabled(!model.keyboardNavigated)
        .onAppear(perform: watchForKeyboardNavigation)
        .onChange(of: model.keyboardNavigated) { stopWatchingForKeyboardNavigation() }
        .onDisappear {
            hoverExitTask?.cancel()
            hoverExitTask = nil
            stopWatchingForKeyboardNavigation()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            hoverExitTask?.cancel()
            pointerX = nil
            hoveredIndex = nil
            suppressTooltipDelay = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigation Dock")
    }

    private func dockButtons(items: [NavItem], layout: (scales: [CGFloat], totalWidth: CGFloat), effectiveHoveredIndex: Int?) -> some View {
        HStack(alignment: .bottom, spacing: Self.spacing) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                let scale = layout.scales[index]
                let lift = DockMath.lift(scale: scale, maxScale: Self.maxScale, maxLift: Self.maxLift)
                dockButton(
                    item: item,
                    index: index,
                    scale: scale,
                    lift: lift,
                    isHovered: effectiveHoveredIndex == index
                )
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            guard !reduceMotion, NSApp.isActive else { return }
            switch phase {
            case .active(let location):
                hoverExitTask?.cancel()
                let nextHover = nearestIndex(x: location.x, scales: layout.scales)
                if pointerX == nil {
                    Motion.perform(reduceMotion, Motion.dockLens) {
                        pointerX = location.x
                        hoveredIndex = nextHover
                        suppressTooltipDelay = true
                    }
                } else {
                    withAnimation(Motion.dockFollow) {
                        pointerX = location.x
                        hoveredIndex = nextHover
                    }
                }
            case .ended:
                schedulePointerReset()
            }
        }
    }

    // MARK: Dock Plate Material

    private var dockGlassPlate: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return ZStack {
            shape.fill(Palette.backgroundInk.opacity(isOpaque ? 0.96 : 0.48))
            if !isOpaque {
                shape.fill(.ultraThinMaterial).opacity(0.65)
                shape.fill(LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.16), location: 0),
                        .init(color: Palette.pool.opacity(0.12), location: 0.35),
                        .init(color: .black.opacity(0.22), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                GlassNoise.fill(shape, opacity: 0.025)
            }
            // Sculpted glass rim highlight
            if isHighContrast {
                shape.strokeBorder(Palette.cream.opacity(0.65), lineWidth: 1.5)
            } else {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.58), Palette.pool.opacity(0.24), .white.opacity(0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.1
                )
            }
        }
        .elevated(.floating)
    }

    // MARK: Dock Items

    private func dockButton(
        item: NavItem,
        index: Int,
        scale: CGFloat,
        lift: CGFloat,
        isHovered: Bool
    ) -> some View {
        let selected = isSelected(item)
        let badge = badgeText(for: item)
        let iconSide = baseSize * scale
        let iconBaseSize = baseSize
        let shortcutNum = shortcutIndex(for: item)

        return Button {
            Haptic.beat()
            Motion.perform(reduceMotion, Motion.module) {
                model.navigate(to: item.destination)
            }
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .bottom) {
                    DockIconArtwork(item: item, size: baseSize, selected: selected, highlighted: isHovered)
                        .drawingGroup()
                        .scaleEffect(scale, anchor: .bottom)
                        .overlay(alignment: .topTrailing) {
                            if let badge {
                                Text(badge)
                                    .font(.system(size: 8.5, weight: .bold))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .fixedSize()
                                    .foregroundStyle(Palette.onAccent)
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(item.accent))
                                    .overlay(Capsule().strokeBorder(Palette.backgroundInk, lineWidth: 1))
                                    .offset(x: 4, y: -4 - (iconSide - baseSize))
                            }
                        }
                        .overlay(alignment: .top) {
                            if isHovered {
                                tooltipPill(for: item)
                                    .fixedSize()
                                    .alignmentGuide(.top) { $0[.bottom] + (badge != nil ? 12 : 8) + (iconSide - iconBaseSize) }
                                    .allowsHitTesting(false)
                                    .transition((reduceMotion || suppressTooltipDelay) ? .identity : .opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
                            }
                        }
                }
                .frame(width: iconSide, height: baseSize, alignment: .bottom)
                .offset(y: lift)

                Text(dockLabel(for: item))
                    .font(.system(size: 10.5, weight: selected || isHovered ? .semibold : .medium))
                    .foregroundStyle(selected || isHovered ? Palette.cream : Palette.cream.opacity(0.92))
                    .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if selected {
                    Capsule()
                        .fill(item.accent)
                        .frame(width: 14, height: 3.5)
                        .matchedGeometryEffect(id: "dock.activeIndicator", in: activeLens)
                } else {
                    Color.clear.frame(width: 14, height: 3.5)
                }
            }
            // Fixed slot: scaling the icon must not push neighbours or move the pointer target.
            .frame(width: slotWidth)
            .contentShape(Rectangle())
        }
        .buttonStyle(DockButtonStyle())
        .zIndex(isHovered ? 10 : 0)
        .contextMenu {
            Button("Open \(item.title)") {
                model.navigate(to: item.destination)
            }
            if case .module(let mod) = item {
                Button("Scan \(item.title)") {
                    model.showModule(mod)
                    model.flow(mod)?.startScan()
                }
            }
            Divider()
            Button("Search Workspaces… (⌘K)") {
                onOpenSearch()
            }
            Button(model.sidebarCollapsedByUser ? "Pin Dock Always Visible (⌃⌘S)" : "Auto-Hide Dock (⌃⌘S)") {
                model.setSidebarExpanded(model.sidebarCollapsedByUser)
            }
        }
        .accessibilityLabel(item.title)
        .accessibilityValue(badge.map { "\($0)" } ?? (shortcutNum.map { "⌘\($0)" } ?? ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Open \(item.title)")
    }

    private var dividerBar: some View {
        Rectangle()
            .fill(LinearGradient(colors: [.clear, Palette.cream.opacity(0.24), .clear], startPoint: .top, endPoint: .bottom))
            .frame(width: 1, height: baseSize * 0.95)
            .padding(.bottom, 6)
    }

    private var searchDockButton: some View {
        Button(action: onOpenSearch) {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(isOpaque ? Palette.backgroundInk : Palette.cream.opacity(0.09))
                        .overlay(
                            Circle().strokeBorder(
                                isHighContrast ? Palette.cream.opacity(0.65) : .white.opacity(0.24),
                                lineWidth: isHighContrast ? 1.5 : 0.9
                            )
                        )
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: baseSize * 0.38, weight: .semibold))
                        .foregroundStyle(Palette.cream)
                }
                .frame(width: baseSize * 0.88, height: baseSize * 0.88)

                Text("Search")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Palette.cream.opacity(0.92))
                    .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                    .lineLimit(1)

                Color.clear.frame(width: 14, height: 3.5)
            }
        }
        .buttonStyle(DockButtonStyle())
        .help("Search workspaces (⌘K)")
        .accessibilityLabel("Search workspaces")
        .accessibilityHint("Opens Command Palette (Command K)")
    }

    private var overflowMenuButton: some View {
        Menu {
            ForEach(Self.compactOverflowItems) { item in
                Button {
                    Motion.perform(reduceMotion, Motion.module) { model.navigate(to: item.destination) }
                } label: {
                    Label(item.title, systemImage: item.symbol)
                }
            }
#if !APP_STORE
            Divider()
            Button("Get Housekeeper Pro…") {
                NotificationCenter.default.post(name: .openProComparison, object: nil)
            }
#endif
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(isOpaque ? Palette.backgroundInk : Palette.cream.opacity(0.09))
                        .overlay(
                            Circle().strokeBorder(
                                isHighContrast ? Palette.cream.opacity(0.65) : .white.opacity(0.24),
                                lineWidth: isHighContrast ? 1.5 : 0.9
                            )
                        )
                    Image(systemName: "ellipsis")
                        .font(.system(size: baseSize * 0.38, weight: .semibold))
                        .foregroundStyle(Palette.cream)
                }
                .frame(width: baseSize * 0.88, height: baseSize * 0.88)

                Text("More")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Palette.cream.opacity(0.92))
                    .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                    .lineLimit(1)

                Color.clear.frame(width: 14, height: 3.5)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("More workspaces")
    }

    // MARK: Floating Tooltip

    private func tooltipPill(for item: NavItem) -> some View {
        let badge = badgeText(for: item)
        let shortcut = shortcutIndex(for: item).map { "⌘\($0)" }

        return HStack(spacing: 7) {
            Text(item.title)
                .font(TypeScale.captionStrong)
                .foregroundStyle(Palette.cream)
            if let badge {
                Text(badge)
                    .font(TypeScale.badge)
                    .monospacedDigit()
                    .foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(item.accent))
            } else if let shortcut {
                Text(shortcut)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.secondary)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(Palette.backgroundInk.opacity(isOpaque ? 0.96 : 0.88))
                .overlay(
                    Capsule().strokeBorder(
                        isHighContrast ? Palette.cream.opacity(0.65) : .white.opacity(0.32),
                        lineWidth: isHighContrast ? 1.5 : 0.8
                    )
                )
        )
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .accessibilityHidden(true)
    }

    // MARK: Helpers

    private func dockLabel(for item: NavItem) -> String {
        switch item {
        case .home: "Home"
        case .module(.smartCare): "Overview"
        case .module(.spaceLens): "Atlas"
        case .module(.myClutter): "Files"
        case .module(.applications): "Apps"
        case .module(.performance): "Monitor"
        case .module(.protection): "Privacy"
        case .module(.cleanup): "Reclaim"
        case .utilities: "Utilities"
        case .history: "Recovery"
        case .settings: "Settings"
        }
    }

    private func nearestIndex(x: CGFloat, scales: [CGFloat]) -> Int? {
        guard !scales.isEmpty else { return nil }
        // Slots are fixed, so the hovered item comes from x alone, not from changing icon widths.
        let step = slotWidth + Self.spacing
        let index = Int(floor(max(0, x) / step))
        return min(max(index, 0), scales.count - 1)
    }

    private func schedulePointerReset() {
        hoverExitTask?.cancel()
        hoverExitTask = Task {
            try? await Task.sleep(for: .milliseconds(55))
            guard !Task.isCancelled else { return }
            Motion.perform(reduceMotion, Motion.dockLens) {
                pointerX = nil
                hoveredIndex = nil
                suppressTooltipDelay = false
            }
        }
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

    private func shortcutIndex(for item: NavItem) -> Int? {
        guard case .module(let id) = item else { return nil }
        return AppCommands.modules.firstIndex(of: id).map { $0 + 1 }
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

private struct DockButtonStyle: ButtonStyle {
    @Environment(\.reduceMotionEffective) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.96 : 1.0))
            .opacity(reduceMotion && configuration.isPressed ? 0.8 : 1.0)
            .animation(reduceMotion ? nil : Motion.snappy, value: configuration.isPressed)
    }
}

/// Sculpted three-dimensional optical glass icon artwork for each workspace destination in the Dock.
private struct DockIconArtwork: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let item: NavItem
    let size: CGFloat
    let selected: Bool
    let highlighted: Bool

    var body: some View {
        let isOpaque = opaque || GlassSupport.forceOpaque
        let isHighContrast = contrast == .increased || GlassSupport.forceHighContrast
        let accent = item.accent
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)

        ZStack {
            if isOpaque {
                shape.fill(Palette.backgroundInk)
            }

            // Layered optical medallion base
            shape
                .fill(LinearGradient(
                    colors: selected
                        ? [accent.opacity(0.46), Palette.backgroundInk.opacity(0.60)]
                        : [accent.opacity(highlighted ? 0.55 : 0.28), Palette.backgroundDeep.opacity(0.90)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))

            // Internal optical light sweep
            shape
                .fill(LinearGradient(
                    colors: [.white.opacity(selected ? 0.42 : (highlighted ? 0.34 : 0.18)), .clear],
                    startPoint: .topLeading,
                    endPoint: .center
                ))

            if let emblemKind {
                OpticalUtilityEmblem(kind: emblemKind, accent: accent, size: size * 0.86)
            } else {
                Image(systemName: iconSymbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(LinearGradient(
                        colors: [.white, Palette.champagne.opacity(0.9)],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
            }

            // Sculpted specular glass bevel rim
            if isHighContrast {
                shape.strokeBorder(Palette.cream.opacity(selected ? 0.90 : 0.65), lineWidth: 1.5)
            } else if selected {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Palette.cream, accent.opacity(0.75), Palette.cream.opacity(0.40)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.35
                )
            } else {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(highlighted ? 0.72 : 0.40),
                            accent.opacity(0.32),
                            .white.opacity(0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
            }
        }
        .frame(width: size, height: size)
        .shadow(
            color: selected ? accent.opacity(isOpaque ? 0.28 : 0.42) : .black.opacity(highlighted ? 0.45 : 0.26),
            radius: selected ? 10 : (highlighted ? 10 : 5),
            y: selected ? 4 : (highlighted ? 5 : 2)
        )
    }

    private var emblemKind: OpticalUtilityEmblem.Kind? {
        switch item {
        case .home: nil
        case .module(.cleanup): .cleanup
        case .module(.myClutter): .clutter
        case .module(.performance): .performance
        case .module(.protection): .protection
        case .module(.applications): .applications
        case .module(.spaceLens): .atlas
        case .module(.smartCare): nil
        case .history: .recovery
        case .utilities, .settings: nil
        }
    }

    private var iconSymbol: String {
        switch item {
        case .home: "laptopcomputer"
        case .module(.smartCare): "waveform.path.ecg"
        case .utilities: "wrench.and.screwdriver.fill"
        case .settings: "gearshape.fill"
        default: item.symbol
        }
    }
}