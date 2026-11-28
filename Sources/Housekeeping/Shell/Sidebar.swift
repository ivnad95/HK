import HousekeepingCore
import SwiftUI

/// What a hover label points at while the sidebar shows icons only.
enum SidebarTarget: Hashable {
    case module(ModuleID), history, settings, toggle, disk
}

/// Modules in sections (Overview, Clean, Optimize, Protect) with their last-result badges, then the startup disk's
/// free space, History, Settings and the expand/collapse toggle. Collapsed, it shows icons only, and hovering one
/// shows its name beside it.
struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Namespace private var selection
    let collapsed: Bool
    /// The row under the pointer (its name shows beside it while collapsed), and the pending clear when it leaves.
    @State private var hovered: SidebarTarget?
    @State private var hoverExit: Task<Void, Never>?
    @State private var disk = DiskGauge()
    /// True once Tab or an arrow key has been pressed anywhere in the app; the focus ring stays hidden until then.
    @State private var keyMonitor: Any?

    static let collapsedWidth: CGFloat = 78 // wide enough for the window controls
    static let expandedWidth: CGFloat = 204

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.pair) {
            brand
            ForEach(ModuleSection.allCases) { section in
                SidebarSectionHeader(section: section, collapsed: collapsed)
                ForEach(section.modules) { module in moduleRow(module) }
            }
            Spacer(minLength: 8)
            SidebarDiskIndicator(gauge: disk, collapsed: collapsed) { hover(.disk, $0) }
                .sidebarAnchor(.disk)
                .padding(.bottom, Metrics.tight)
            Button {
                Motion.perform(reduceMotion) { model.showingHistory = true; model.showingSettings = false }
            } label: {
                UtilityRow(symbol: "clock.arrow.circlepath", title: "History", collapsed: collapsed,
                           selected: model.showingHistory) { hover(.history, $0) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("History")
            .accessibilityHint("Everything Housekeeper moved to the Trash, with Put Back")
            .accessibilityAddTraits(model.showingHistory ? .isSelected : [])
            .sidebarAnchor(.history)
            Button {
                Motion.perform(reduceMotion) { model.showSettings() }
            } label: {
                UtilityRow(symbol: "gearshape", title: "Settings", collapsed: collapsed,
                           selected: model.showingSettings) { hover(.settings, $0) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .accessibilityAddTraits(model.showingSettings ? .isSelected : [])
            .sidebarAnchor(.settings)
            if let update = model.availableUpdate {
                Button {
                    Motion.perform(reduceMotion) { model.showingUpdateSheet = true }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Palette.amber)
                        if !collapsed {
                            Text("v\(update.version) Ready")
                                .font(TypeScale.captionStrong)
                                .foregroundStyle(Palette.cream)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, collapsed ? 8 : 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(Palette.amber.opacity(0.18))
                            .overlay(Capsule().stroke(Palette.amber.opacity(0.4), lineWidth: 1))
                    )
                }
                .buttonStyle(.plain)
                .hoverLift(scale: 1.04)
                .accessibilityLabel("Update to version \(update.version) is ready")
                .accessibilityHint("Opens release details and download")
                .padding(.top, Metrics.tight)
            }
            SidebarToggle(collapsed: collapsed, onHover: { hover(.toggle, $0) }) {
                model.setSidebarExpanded(collapsed)
            }
            .sidebarAnchor(.toggle)
            .padding(.top, Metrics.tight)
            .padding(.bottom, Metrics.inner)
        }
        .padding(.horizontal, Metrics.compact)
        .frame(width: collapsed ? Self.collapsedWidth : Self.expandedWidth)
        .frame(maxHeight: .infinity)
        .glassSurface(cornerRadius: Metrics.cardRadius)
        // With Full Keyboard Access on, AppKit makes the window's first key view (the first row here) first
        // responder as soon as the window becomes key, so its ring showed at launch before any keyboard use. Focus
        // itself is untouched (Tab order, VoiceOver); only the ring waits for the first navigation key.
        .focusEffectDisabled(!model.keyboardNavigated)
        .onAppear(perform: watchForKeyboardNavigation)
        .onChange(of: model.keyboardNavigated) { stopWatchingForKeyboardNavigation() }
        .onDisappear(perform: stopWatchingForKeyboardNavigation) // never left registered by a torn-down sidebar
        // Outside the glass, so nothing clips it; RootView draws the sidebar above the content.
        .overlayPreferenceValue(SidebarAnchors.self) { anchors in hoverLabel(anchors) }
        .onChange(of: collapsed) {
            // Rows move under a resting pointer; keep only the toggle's label (it now says what a click does).
            if hovered != .toggle { hovered = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }

    private func moduleRow(_ module: ModuleID) -> some View {
        SidebarRow(module: module, collapsed: collapsed,
                   selected: model.selectedModule == module && !model.showingHistory && !model.showingSettings,
                   badge: model.moduleBadges[module], selection: selection,
                   onHover: { hover(.module(module), $0) }) {
            Motion.perform(reduceMotion) {
                model.selectedModule = module
                model.showingHistory = false
                model.showingSettings = false
            }
        }
        .sidebarAnchor(.module(module))
    }


    private var brand: some View {
        HStack(spacing: Metrics.control) {
            BrandMark(side: 30)
            if !collapsed {
                Text("Housekeeper").font(TypeScale.headline)
                    .lineLimit(1)
                    .fixedSize()
                    .transition(reduceMotion ? .identity : .sidebarText)
            }
        }
        .frame(height: 32)
        .padding(.leading, collapsed ? 0 : 6)
        .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
        .padding(.top, Metrics.section)
        .padding(.bottom, Metrics.tight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Housekeeper")
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Hover labels

    /// The row whose label shows: the hovered one (development builds: or the autopilot's `HK_SIDEBAR_HOVER`).
    private var labelTarget: SidebarTarget? {
#if HOUSEKEEPER_DEV
        SidebarAutopilot.hover ?? hovered
#else
        hovered
#endif
    }

    /// One label that appears at once beside the hovered icon and glides between rows.
    private func hoverLabel(_ anchors: [SidebarTarget: Anchor<CGRect>]) -> some View {
        GeometryReader { proxy in
            if collapsed, let target = labelTarget, let anchor = anchors[target] {
                let row = proxy[anchor]
                SidebarHoverLabel(title: title(of: target), detail: detail(of: target), accent: accent(of: target))
                    .frame(height: SidebarHoverLabel.height)
                    .offset(x: proxy.size.width + 10, y: row.midY - SidebarHoverLabel.height / 2)
                    .transition(reduceMotion ? .identity : .hoverLabel)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true) // each control already has its own label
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

    private func hover(_ target: SidebarTarget, _ inside: Bool) {
        if inside {
            hoverExit?.cancel()
            // Fades in when it first appears; glides when the pointer moves to the next row.
            Motion.perform(reduceMotion, hovered == nil ? Motion.quick : Motion.snappy) { hovered = target }
        } else if hovered == target {
            // A short grace period, so moving across the gap between rows glides instead of blinking.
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
        case .module(let module): ModuleStyle.of(module).title
        case .history: "History"
        case .settings: "Settings"
        case .toggle: collapsed ? "Expand sidebar" : "Collapse sidebar"
        case .disk: disk.freeText ?? "Startup disk"
        }
    }

    private func detail(of target: SidebarTarget) -> String? {
        switch target {
        case .module(let module): model.moduleBadges[module]
        case .toggle: "⌃⌘S"
        case .disk: disk.totalText
        case .history, .settings: nil
        }
    }

    private func accent(of target: SidebarTarget) -> Color? {
        if case .module(let module) = target { return ModuleStyle.of(module).accent }
        return nil
    }
}

private struct SidebarAnchors: PreferenceKey {
    static var defaultValue: [SidebarTarget: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [SidebarTarget: Anchor<CGRect>], nextValue: () -> [SidebarTarget: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    func sidebarAnchor(_ target: SidebarTarget) -> some View {
        anchorPreference(key: SidebarAnchors.self, value: .bounds) { [target: $0] }
    }
}
