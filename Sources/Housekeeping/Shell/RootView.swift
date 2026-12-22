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
        GeometryReader { windowGeo in
            ZStack(alignment: .bottom) {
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
                        .padding(.leading, 78) // clear top-left window traffic lights cleanly
                        .padding(.trailing, Metrics.inner)
                        .padding(.top, Metrics.compact)
                    }
                    if access == .card {
                        OnboardingAccessCard()
                            .padding(.horizontal, Metrics.inner)
                            .padding(.top, showsBannerRow ? 0 : 28)
                            .transition(.blurFade)
                    }
                    GeometryReader { geometry in
                        content
                            .safeAreaPadding(.bottom, Self.dockInset(collapsed: model.sidebarCollapsedByUser))
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                            .mask { Self.dockEdgeMask(collapsed: model.sidebarCollapsedByUser) }
                            .clipped()
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { areaHeight = $0 }
                    }
                }
                .padding(.top, showsBannerRow || access == .card ? 0 : 22)
                .animation(reduceMotion ? nil : Motion.spring, value: access)
                .animation(reduceMotion ? nil : Motion.spring, value: model.access.justGranted)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { columnHeight = $0 }
                .onChange(of: access == .card && contentHeight > areaHeight + 1) { _, cardOverflows in
                    if cardOverflows { blockCardIfStillOverflowing() }
                }

                OpticalDock(
                    availableWidth: windowGeo.size.width,
                    isWorkActive: model.windowWorkActive,
                    isSearchOpen: showCommandPalette
                ) {
                    showCommandPalette = true
                }
                .zIndex(15)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .background(GlassBackdrop(accent: backdropAccent, atmosphere: currentAtmosphere))
        .tint(Palette.freeAction)
        .foregroundStyle(Palette.cream)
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
        .onReceive(NotificationCenter.default.publisher(for: .openCommandPalette)) { _ in
            showCommandPalette = true
        }
#if !APP_STORE
        .onReceive(NotificationCenter.default.publisher(for: .openProComparison)) { _ in
            showProComparison = true
        }
        .sheet(isPresented: $showProComparison) { ProComparisonView() }
#endif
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
        .overlay {
            if showCommandPalette {
                CommandPaletteOverlay(isPresented: $showCommandPalette)
                    .transition(reduceMotion ? .identity : .opacity)
                    .zIndex(30)
            }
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

    private var reduceMotion: Bool {
#if HOUSEKEEPER_DEV
        return systemReduceMotion || model.settings.reduceMotion || SidebarAutopilot.forceReduceMotion
#else
        return systemReduceMotion || model.settings.reduceMotion
#endif
    }

    /// Room kept clear for the dock below every screen.
    static func dockInset(collapsed: Bool) -> CGFloat { collapsed ? 16 : 96 }

    /// Content that scrolls past the dock's top edge fades out over a few points and is hidden below it, so text
    /// never shows through the dock's glass (most visible in the macOS 14–25 fallback). Screens lay out above the
    /// inset, so nothing at rest is affected.
    static func dockEdgeMask(collapsed: Bool) -> some View {
        let inset = dockInset(collapsed: collapsed)
        let fade: CGFloat = min(14, inset)
        return VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: fade)
            Color.clear.frame(height: inset - fade)
        }
    }

    @State private var contentHeight: CGFloat = 0
    @State private var areaHeight: CGFloat = 0
    @State private var columnHeight: CGFloat = 0
    @State private var cardBlocked: (module: ModuleID, height: CGFloat)?
    @State private var showCommandPalette = false
#if !APP_STORE
    @State private var showProComparison = false
#endif

    private var backdropAccent: Color {
        if model.showingHome { return Palette.peach }
        if model.showingUtilities { return Palette.freeAction }
        if model.showingHistory { return Palette.mint }
        if model.showingSettings { return Palette.turquoise }
        return ModuleStyle.of(model.selectedModule).accent
    }

    private var currentAtmosphere: WorkspaceAtmosphere {
        if model.showingHome { return .home }
        if model.showingUtilities { return .utilities }
        if model.showingHistory { return .history }
        if model.showingSettings { return .settings }
        return .of(model.selectedModule)
    }

    private var content: some View {
        let destination = currentDestination
        let isModule = if case .module = destination { true } else { false }
        return ZStack {
            ForEach(model.mountedModules, id: \.self) { module in
                ModuleRouter(module: module)
                    .environment(\.animateEntrance, !model.seenModules.contains(module))
                    .onAppear {
                        model.seenModules.insert(module)
                        model.touchMountedModule(module)
                    }
                    .opacity(destination == .module(module) ? 1 : 0)
                    .allowsHitTesting(destination == .module(module))
                    // A parked tree keeps its state, but nothing in it may take focus, press or key equivalents.
                    .disabled(destination != .module(module))
                    .accessibilityHidden(destination != .module(module))
                    .zIndex(destination == .module(module) ? 1 : 0)
            }
            if !isModule {
                Group {
                    switch destination {
                    case .utilities: UtilitiesView()
                    case .history: HistoryView()
                    case .settings: SettingsView(embedded: true)
                    default: HomeView()
                    }
                }
                .id(destination)
                .transition(reduceMotion ? .opacity : .screenSwitch)
                .zIndex(2)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: destination)
    }

    private var currentDestination: ShellDestination {
        if model.showingUtilities { return .utilities }
        if model.showingHistory { return .history }
        if model.showingSettings { return .settings }
        if model.showingHome { return .home }
        return .module(model.selectedModule)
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

/// ⌘K Command Palette for instant keyboard search and navigation across all workspaces.
private struct CommandPaletteOverlay: View {
    @Environment(AppModel.self) private var model
    @Binding var isPresented: Bool
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private struct WorkspaceItem: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let action: (AppModel) -> Void
    }

    private static let items: [WorkspaceItem] = [
        WorkspaceItem(id: "home", title: "Home", symbol: "house.fill") { $0.showHome() },
        WorkspaceItem(id: "overview", title: "System Overview", symbol: "gauge.with.dots.needle.33percent") { navigate($0, to: .smartCare) },
        WorkspaceItem(id: "atlas", title: "Storage Atlas", symbol: "square.grid.2x2") { navigate($0, to: .spaceLens) },
        WorkspaceItem(id: "explorer", title: "File Explorer", symbol: "folder") { navigate($0, to: .myClutter) },
        WorkspaceItem(id: "reclaim", title: "Reclaim", symbol: "trash") { navigate($0, to: .cleanup) },
        WorkspaceItem(id: "monitor", title: "Resource Monitor", symbol: "cpu") { navigate($0, to: .performance) },
        WorkspaceItem(id: "privacy", title: "Privacy & Integrity", symbol: "lock.shield") { navigate($0, to: .protection) },
        WorkspaceItem(id: "apps", title: "App Manager", symbol: "square.stack.3d.up") { navigate($0, to: .applications) },
        WorkspaceItem(id: "utilities", title: "Utilities", symbol: "wrench.and.screwdriver") { $0.showUtilities() },
        WorkspaceItem(id: "recovery", title: "Recovery Centre", symbol: "arrow.uturn.backward.circle") {
            $0.showingHistory = true
            $0.showingSettings = false
        },
        WorkspaceItem(id: "settings", title: "Settings", symbol: "gearshape") { $0.showSettings() }
    ]

    private static func navigate(_ model: AppModel, to module: ModuleID) {
        model.seenModules.insert(module)
        model.showModule(module)
    }

    private var filtered: [WorkspaceItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Self.items }
        return Self.items.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }
            VStack(spacing: 0) {
                HStack(spacing: Metrics.compact) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Palette.secondary)
                    TextField("Jump to workspace…", text: $query)
                        .textFieldStyle(.plain)
                        .font(TypeScale.title)
                        .focused($searchFocused)
                        .onSubmit {
                            if let first = filtered.first { select(first) }
                        }
                    Button("Esc") { isPresented = false }
                        .buttonStyle(.plain)
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.tertiary)
                        .keyboardShortcut(.cancelAction)
                }
                .padding(Metrics.card)
                Divider().opacity(0.15)
                ScrollView {
                    VStack(spacing: Metrics.pair) {
                        ForEach(filtered) { item in
                            Button { select(item) } label: {
                                HStack(spacing: Metrics.compact) {
                                    Image(systemName: item.symbol)
                                        .foregroundStyle(Palette.freeAction)
                                        .frame(width: 20)
                                    Text(item.title)
                                        .font(TypeScale.body)
                                        .foregroundStyle(Palette.cream)
                                    Spacer()
                                }
                                .padding(.horizontal, Metrics.compact)
                                .padding(.vertical, Metrics.inset)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(Metrics.compact)
                }
                .frame(maxHeight: 300)
            }
            .frame(width: 460)
            .glassSurface(cornerRadius: Metrics.cardRadius)
            .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
        }
        .onAppear { searchFocused = true }
    }

    private func select(_ item: WorkspaceItem) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            item.action(model)
            isPresented = false
        }
    }
}
