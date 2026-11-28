import AppKit
import HousekeepingCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
#if HOUSEKEEPER_DEV
    @Environment(\.openSettings) private var openSettings // the autopilot's `settings` step
#endif

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(collapsed: model.isSidebarCollapsed)
                .padding([.leading, .bottom], Metrics.control)
                .padding(.top, Metrics.pair) // starts below the window controls
                .zIndex(1) // its hover labels float over the content
            VStack(spacing: Metrics.inset) {
                if showsBannerRow {
                    HStack(spacing: Metrics.compact) {
#if HOUSEKEEPER_DEV
                        if model.roots.isOverridden && DevRootBanner.isShown {
                            DevRootBanner(path: model.roots.root.path)
                        }
#endif
                        ForEach(model.storageProblems, id: \.self) { problem in
                            Banner(symbol: "exclamationmark.triangle", text: problem, tint: Palette.warning)
                        }
                        if access == .banner { OnboardingAccessBanner().transition(.blurFade) }
                        if model.access.justGranted { OnboardingGrantedNote().transition(.blurFade) }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Metrics.inner)
                    .padding(.top, Metrics.compact)
                }
                if access == .card {
                    OnboardingAccessCard()
                        .padding(.horizontal, Metrics.inner)
                        .padding(.top, showsBannerRow ? 0 : 2) // level with the sidebar's top
                        .transition(.blurFade)
                }
                // Pinned to the top: if a screen needs more height than is left (small window plus the
                // card), it runs into its own bottom padding instead of pushing everything under the title bar.
                GeometryReader { geometry in
                    content
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { areaHeight = $0 }
                }
            }
            .animation(reduceMotion ? nil : Motion.spring, value: access)
            .animation(reduceMotion ? nil : Motion.spring, value: model.access.justGranted)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { columnHeight = $0 }
            .onChange(of: access == .card && contentHeight > areaHeight + 1) { _, cardOverflows in
                if cardOverflows { blockCardIfStillOverflowing() }
            }
        }
        .frame(minWidth: labelsMinimumWidth)
        .onChange(of: needsRoomForLabels, initial: true) { _, needed in makeRoomForLabels(needed) }
        .background(GlassBackdrop(accent: ModuleStyle.of(model.selectedModule).accent,
                                  seed: ModuleID.allCases.firstIndex(of: model.selectedModule) ?? 0))
        .tint(Palette.freeAction)
        .foregroundStyle(Palette.cream)
        // The sidebar's width, and the content beside it, change together (instantly with Reduce Motion).
        .animation(reduceMotion ? nil : Motion.screen, value: model.isSidebarCollapsed)
        .environment(\.reduceMotionEffective, reduceMotion)
#if HOUSEKEEPER_DEV
        .task { await SidebarAutopilot.apply(model) }
        .task { await Autopilot.run(model, openSettings: openSettings) }
        .task { await ModuleSwitchBench.drive(model) }
        .onChange(of: model.selectedModule) { old, new in ModuleSwitchBench.switched(from: old, to: new) }
#endif
        .task { model.access.check() }
        .task {
            if let interval = HousekeepingApp.launchInterval {
                HousekeepingApp.launchInterval = nil
                BenchSignposts.end("app.launch", interval)
            }
            model.warmUpAfterFirstPaint()
        } // M26: store reads and system registrations, after first paint
        // Re-check whenever Housekeeper comes back, e.g. from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.access.check()
        }
        // Access granted (or taken away): the leftovers offer retries watching the Trash (M22 D17).
        .onChange(of: model.access.status) {
            model.applications?.trashOffer.apply(enabled: model.settings.offerLeftoversOnTrash)
        }
        .overlayPreferenceValue(WorkingLensVisible.self) { showingLens in
#if HOUSEKEEPER_DEV
            if Self.edgeEnabled { windowEdge(softened: showingLens) }
#else
            windowEdge(softened: showingLens)
#endif
        }
        .sheet(isPresented: Bindable(model).showingUpdateSheet) {
            if let release = model.availableUpdate {
                WhatsNewSheet(release: release) {
                    model.releaseUpdates?.openDownload(release)
                } onDismiss: {
                    model.showingUpdateSheet = false
                }
            }
        }
    }

#if HOUSEKEEPER_DEV
    private static let edgeEnabled = ProcessInfo.processInfo.environment["HK_DISABLE_WINDOW_EDGE"] != "1"
#endif
    private func windowEdge(softened: Bool) -> some View {
        WindowWorkEdge(active: model.windowWorkActive, reduced: reduceMotion, softened: softened)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Where the Full Disk Access reminder goes: a card on landing pages, a slim banner elsewhere,
    /// and the slim banner on a landing page that doesn't fit with the card (its Scan button stays visible).
    private enum AccessPlacement { case none, card, banner }

    private var showsBannerRow: Bool {
#if HOUSEKEEPER_DEV
        if model.roots.isOverridden && DevRootBanner.isShown { return true }
#endif
        return !model.storageProblems.isEmpty || access == .banner || model.access.justGranted
    }

    private var access: AccessPlacement {
        guard model.access.showsReminder else { return .none }
        guard model.isShowingLandingPage else { return .banner }
        if let blocked = cardBlocked, blocked.module == model.selectedModule, columnHeight <= blocked.height + 1 {
            return .banner // tried at this height; retried once the window is taller
        }
        return .card
    }

    /// Waits for screen transitions to settle (both screens overlap while they cross-fade), then blocks the
    /// card for this landing page and window height if the page still runs past the bottom.
    private func blockCardIfStillOverflowing() {
        let module = model.selectedModule
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard access == .card, module == model.selectedModule, contentHeight > areaHeight + 1 else { return }
            cardBlocked = (module, columnHeight)
        }
    }

    private var reduceMotion: Bool { systemReduceMotion || model.settings.reduceMotion }

    // MARK: Room for the sidebar's labels

    /// The window's minimum width (HousekeepingApp), which review screens are laid out for with the icon-only sidebar.
    private static let designedMinimumWidth: CGFloat = 980

    /// The sidebar is kept expanded on a screen that asked for the icon-only sidebar.
    private var needsRoomForLabels: Bool { model.sidebarScreenWantsRoom && !model.isSidebarCollapsed }
    @State private var labelsMinimumWidth: CGFloat?

    /// Gives such a screen the width it was designed for: the window widens by the labels' width when it's
    /// narrower (smoothly, staying on its screen), and can't be made narrower than that while the screen shows.
    /// On a display too small for that, nothing changes.
    private func makeRoomForLabels(_ needed: Bool) {
        guard needed else {
            labelsMinimumWidth = nil
            return
        }
        let width = Self.designedMinimumWidth + Sidebar.expandedWidth - Sidebar.collapsedWidth
        let windows = NSApp.windows.filter { CompanionModel.isMainWindow($0) && $0.isVisible }
        guard !windows.isEmpty, windows.allSatisfy({ ($0.screen?.visibleFrame.width ?? 0) >= width }) else { return }
        var widened = false
        for window in windows where window.frame.width < width {
            guard let screen = window.screen?.visibleFrame else { continue }
            var frame = window.frame
            frame.size.width = width
            frame.origin.x = max(screen.minX, min(frame.origin.x, screen.maxX - width))
            if reduceMotion {
                window.setFrame(frame, display: true)
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.3
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    window.animator().setFrame(frame, display: true)
                }
                widened = true
            }
        }
        guard widened else {
            labelsMinimumWidth = width
            return
        }
        // The minimum applies once the window has widened, so the content never lays out wider than the window.
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            if needsRoomForLabels { labelsMinimumWidth = width }
        }
    }

    @State private var contentHeight: CGFloat = 0
    @State private var areaHeight: CGFloat = 0
    @State private var columnHeight: CGFloat = 0
    @State private var cardBlocked: (module: ModuleID, height: CGFloat)?

    private var content: some View {
        let module = model.selectedModule
        return ZStack {
            if model.showingHistory {
                HistoryView().transition(.blurFade)
            } else if model.showingSettings {
                SettingsView(embedded: true).transition(.blurFade)
            } else {
                // Seen modules come back without their entrance springs; the tree is new (`.id`) so `onAppear`
                // runs after this body read `seenModules`, and the environment holds for the tree's whole life.
                ModuleRouter(module: module)
                    .environment(\.animateEntrance, !model.seenModules.contains(module))
                    .onAppear { model.seenModules.insert(module) }
#if HOUSEKEEPER_DEV
                    .onDisappear { ModuleSwitchBench.treeGone(module) } // inside `.id`, so it goes with the tree
#endif
                    .id(module)
                    .transition(.moduleFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.module, value: model.selectedModule)
        .animation(reduceMotion ? nil : Motion.screen, value: model.showingHistory)
        .animation(reduceMotion ? nil : Motion.screen, value: model.showingSettings)
    }
}

#if HOUSEKEEPER_DEV
/// Development builds: shown whenever HK_ROOT re-bases all paths into a fixture tree.
struct DevRootBanner: View {
    /// `HK_MARKETING=1` leaves the chip out of website captures. The fixture root itself stays active.
    static let isShown = ProcessInfo.processInfo.environment["HK_MARKETING"] != "1"
    let path: String
    var body: some View {
        Banner(symbol: "testtube.2", text: "Development root: \(path)", tint: Palette.mint)
    }
}
#endif

struct Banner: View {
    let symbol: String
    let text: String
    let tint: Color
    var body: some View {
        HStack(spacing: Metrics.inset) {
            // The tint on the icon and the fill; the text in cream passes contrast on the tinted glass (M22 CT-5).
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(text).lineLimit(1).truncationMode(.middle)
        }
        .help(text)
        .accessibilityElement(children: .combine)
        .font(TypeScale.caption)
        .foregroundStyle(Palette.cream)
        .padding(.horizontal, Metrics.inner)
        .padding(.vertical, 5)
        .glassCapsule(tint: tint.opacity(0.18))
    }
}

private struct ReduceMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// System "Reduce motion" or the app's own setting.
    var reduceMotionEffective: Bool {
        get { self[ReduceMotionKey.self] }
        set { self[ReduceMotionKey.self] = newValue }
    }
}
