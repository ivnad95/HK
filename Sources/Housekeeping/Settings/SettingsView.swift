import AppKit
import HousekeepingCore
import SwiftUI

struct SettingsView: View {
    /// M23: true as a page in the main window (one body); false in the Settings scene (⌘,).
    var embedded = false
    @Environment(AppModel.self) private var model
    /// The Settings window is its own scene, so it works out the effective value itself.
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// Stored, so both the page and the ⌘, scene open on the tab last used.
    @AppStorage("settingsTab") private var tab = "general"
    @Namespace private var tabHighlight

    private let tabs: [(id: String, title: String, symbol: String)] = [
        ("general", "General", "gearshape"), ("scanning", "Scanning", "sparkles"),
        ("notifications", "Notifications", "bell.badge"), ("menu", "Menu", "menubar.rectangle"),
        ("ignore", "Ignore List", "eye.slash"), ("updates", "Updates", "arrow.triangle.2.circlepath"),
    ]

    private var actionTint: Color { Palette.freeAction }
    private var selectionTint: Color { Palette.mint }

    var body: some View {
        if embedded {
            // The switcher stays put; only the cards scroll. On appear the window's first responder is cleared:
            // with Full Keyboard Access on, AppKit would focus the first switch and scroll it to the top.
            VStack(spacing: Metrics.gap) {
                settingsHeader
                    .padding(.horizontal, Metrics.page)
                    .padding(.top, Metrics.gap)
                switcher
                ScrollView(.vertical) {
                    content
                        .frame(maxWidth: 760).padding(.horizontal, Metrics.block).padding(.bottom, Metrics.block)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .tint(actionTint)
            .environment(\.reduceMotionEffective, reduceMotion)
            .onAppear {
                tab = model.settingsTab
                DispatchQueue.main.async {
                    // Only the auto-focus: someone who arrived by keyboard keeps their focus.
                    guard !model.keyboardNavigated, let window = NSApp.keyWindow, CompanionModel.isMainWindow(window) else { return }
                    window.makeFirstResponder(nil)
                }
            }
            .onChange(of: model.settingsTab) { _, new in Motion.perform(reduceMotion, Motion.snappy) { tab = new } }
        } else {
            VStack(spacing: 0) {
                switcher
                ScrollView(.vertical) { content.padding(.horizontal, Metrics.block).padding(.vertical, Metrics.gap) }
                    .scrollBounceBehavior(.basedOnSize)
            }
            .frame(width: 700, height: 500)
            .background(GlassBackdrop(accent: selectionTint))
            .tint(actionTint)
            .hideWindowToolbarBackground()
            .environment(\.reduceMotionEffective, reduceMotion)
#if HOUSEKEEPER_DEV
            .onAppear { if let shot = ProcessInfo.processInfo.environment["HK_SETTINGS_TAB"] { tab = shot } } // screenshots
#endif
        }
    }

    private var settingsHeader: some View {
        HStack(spacing: Metrics.inner) {
            IconTile(symbol: "gearshape", accent: selectionTint, size: 48, prominent: true)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text("Settings").font(TypeScale.display).accessibilityAddTraits(.isHeader)
                Text("Manage your preferences and permissions, and explore HouseKeeper Pro.")
                    .font(TypeScale.caption).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Metrics.control)
        }
        .frame(maxWidth: 760, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    /// Glass segmented switcher with a highlight that glides between tabs; on macOS 26 the highlight is Liquid
    /// Glass and morphs from one tab to the next (D6). Pre-26 keeps the glass track and the sliding wash.
    private var switcher: some View {
        GlassGroup {
            HStack(spacing: 4) {
                ForEach(tabs, id: \.id) { item in
                    Button {
                        Motion.perform(reduceMotion, Motion.snappy) { tab = item.id }
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                            .labelStyle(.titleAndIcon)
                            .fixedSize(horizontal: true, vertical: false)
                            .font(tab == item.id ? TypeScale.bodyStrong : TypeScale.body)
                            .foregroundStyle(tab == item.id ? Palette.cream : Palette.secondary)
                            .padding(.horizontal, embedded ? 11 : 9)
                            .padding(.vertical, 7)
                            .tabGlass(selected: tab == item.id, accent: selectionTint, id: "settings.tab", in: tabHighlight)
                            .background { if tab == item.id, !GlassSupport.isLiquid { highlight } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(tab == item.id ? [.isSelected, .isButton] : .isButton)
                }
            }
            .padding(4)
            .modifier(SwitcherTrack())
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
        .padding(.top, 14)
    }

    /// The selected tab's capsule before macOS 26: the tinted wash sliding by matched geometry (on 26 the label
    /// itself is glass, see `tabGlass`).
    private var highlight: some View {
        Capsule().fill(selectionTint.opacity(0.22))
            .overlay(Capsule().strokeBorder(selectionTint.opacity(0.45), lineWidth: 0.75))
            .matchedGeometryEffect(id: "settings.tab", in: tabHighlight)
    }

    private var content: some View {
        ZStack(alignment: .top) {
            if tab == "general" { GeneralSettings().transition(.blurFade) }
            if tab == "scanning" { ScanningSettings().transition(.blurFade) } // M6 Smart Care

            if tab == "notifications" { NotificationSettingsView().transition(.blurFade) } // M6 companion
            if tab == "menu" { MenuSettingsView().transition(.blurFade) } // M6 companion
            if tab == "pro" { GeneralSettings().onAppear { tab = "general" } }

            if tab == "ignore" { IgnoreListSettings().transition(.blurFade) }
            if tab == "updates" { UpdateSettingsSection().transition(.blurFade) }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: tab)
    }

    private var reduceMotion: Bool { systemReduceMotion || model.settings.reduceMotion }
}

extension View {
    /// Lets the backdrop run under the title bar (macOS 15+).
    @ViewBuilder func hideWindowToolbarBackground() -> some View {
        if #available(macOS 15.0, *) {
            toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            self
        }
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: Metrics.card) {
            GetProSettingsCard()
            SettingsCard("General") {
                SettingsToggle("Reduce motion",
                               detail: "Reduces interface transitions. Scanning and progress indicators remain animated.",
                               isOn: Binding(
                                   get: { model.settings.reduceMotion },
                                   set: { value in model.updateSettings { $0.reduceMotion = value } }))
                SettingsHairline()
                // The Dock switch lives in the Menu tab, next to why it only hides with the menu-bar icon (M22 D18).
                SettingsToggle("Play sounds", isOn: Binding(
                    get: { model.settings.playSounds },
                    set: { value in model.updateSettings { $0.playSounds = value } }))
                SettingsHairline()
                LeftoversOfferSetting()
            }
            HelperSettingsSection() // M8 helper

            FinderIntegrationSection() // M8 integrations

            SettingsCard("Access") { FullDiskAccessSetting() } // M7 shell
            SettingsCard("Storage") {
                SettingsRow("Data folder") {
                    Text(Format.path(model.roots.appData.path, roots: model.roots))
                        .font(TypeScale.caption).foregroundStyle(Palette.secondary).textSelection(.enabled)
                }
            }
        }
    }
}

/// Free links to the public Pro page. It does not handle checkout or licence activation.
private struct GetProSettingsCard: View {
    private static let proURL = URL(string: "https://housekeeper-mac.pages.dev/#pro")

    var body: some View {
        if let destination = Self.proURL {
            SettingsCard("HouseKeeper Pro") {
                SettingsRow(
                    "Optional upgrade",
                    detail: "Your Free app stays free. See what’s included and check current purchase options on the HouseKeeper website."
                ) {
                    Link(destination: destination) {
                        Label("Get HouseKeeper Pro", systemImage: "arrow.up.right")
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Opens the HouseKeeper website in your browser")
                    .accessibilityIdentifier("settings.getHouseKeeperPro")
                }
            }
        }
    }
}

/// Applications (M4): offer a leftovers review when an app lands in the Trash.
private struct LeftoversOfferSetting: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.compact) {
            SettingsToggle("Offer to remove leftovers when an app is moved to the Trash", detail: detail, isOn: Binding(
                get: { model.settings.offerLeftoversOnTrash },
                set: { value in
                    model.updateSettings { $0.offerLeftoversOnTrash = value }
                    model.applications?.trashOffer.apply(enabled: value)
                }))
            switch model.applications?.trashOffer.state {
            case .needsPermission?:
                VStack(alignment: .leading, spacing: Metrics.compact) {
                    Text("This copy of Housekeeper can’t read the Trash. If Full Disk Access is already on, quit and reopen the same copy, then check again.")
                        .font(TypeScale.caption).foregroundStyle(Palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open System Settings") { model.openFullDiskAccessSettings() }
                            .buttonStyle(SecondaryButtonStyle())
                        Button("Check Trash Access Again") {
                            model.applications?.trashOffer.apply(enabled: model.settings.offerLeftoversOnTrash)
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
            case .unavailable(let reason)?:
                Text("The Trash can't be watched: \(reason)").font(TypeScale.caption).foregroundStyle(Palette.warning)
            default:
                EmptyView()
            }
        }
    }

    private var detail: String? {
        switch model.applications?.trashOffer.state {
        case .needsPermission?, .unavailable?: nil
        default: "While Housekeeper is open, it notices apps you drag to the Trash and asks whether to review the files they left behind. Nothing is removed without your confirmation."
        }
    }
}

/// Per-module exclusions (SPEC §2.9). Items matching a rule are never listed by scans.
struct IgnoreListSettings: View {
    @Environment(AppModel.self) private var model
    @State private var selection: IgnoreRule.ID?
    @State private var module: ModuleID = .cleanup
    @Namespace private var selected
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.compact) {
            SectionCaption("Exclusions").padding(.leading, Metrics.inset)
            Text("Housekeeper skips these folders and apps when it scans. Click one to select it.")
                .font(TypeScale.caption).foregroundStyle(Palette.secondary).padding(.leading, Metrics.inset)
            VStack(spacing: 2) {
                if model.settings.ignoreRules.isEmpty {
                    Text("No exclusions yet. Add a folder here, or right-click an item while reviewing.")
                        .font(TypeScale.body).foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, minHeight: Metrics.rowHeight, alignment: .leading)
                        .padding(.horizontal, Metrics.control)
                }
                ForEach(model.settings.ignoreRules) { rule in
                    IgnoreRuleRow(title: description(rule), module: ModuleStyle.of(rule.module).title, symbol: icon(rule),
                                  isSelected: selection == rule.id, selection: selected) {
                        Motion.perform(reduceMotion, Motion.snappy) { selection = selection == rule.id ? nil : rule.id }
                    }
                }
            }
            .padding(Metrics.inset)
            .glassSurface(cornerRadius: Metrics.cardRadius)
            HStack(spacing: Metrics.compact) {
                // Space Lens maps everything: hiding folders would misstate sizes (M22 D5).
                ChoiceMenu(label: "Module", value: module,
                           options: ModuleID.allCases.filter { $0 != .smartCare && $0 != .spaceLens },
                           text: { ModuleStyle.of($0).title }) { module = $0 }
                Button("Add…", action: addFolder).buttonStyle(SecondaryButtonStyle()) // folders or files (M22 D20)
                Spacer()
                Button("Remove") {
                    model.updateSettings { $0.ignoreRules.removeAll { $0.id == selection } }
                    selection = nil
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(selection == nil)
                .accessibilityLabel("Remove selected exclusion")
            }
            .padding(.top, Metrics.tight)
        }
    }

    private func icon(_ rule: IgnoreRule) -> String {
        if case .itemID = rule.target { return "shippingbox" }
        return "folder"
    }

    private func description(_ rule: IgnoreRule) -> String {
        switch rule.target {
        case .pathPrefix(let path): Format.path(path, roots: model.roots)
        case .itemID(let id): id
        }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Ignore"
        panel.directoryURL = model.roots.home
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            model.addIgnoreRule(IgnoreRule(module: module, target: .pathPrefix(url.path)))
        }
    }
}

/// One exclusion: path or app, its module on the right; click to select it for Remove.
private struct IgnoreRuleRow: View {
    let title: String
    let module: String
    let symbol: String
    let isSelected: Bool
    let selection: Namespace.ID
    let select: () -> Void

    var body: some View {
        // A Button, so the row is reachable with Tab and arrow keys (Remove needs a selection).
        Button(action: select) {
            ListRow(title: title, value: module, icon: .tile(symbol, IconTile.neutral), selected: isSelected,
                    titleTruncation: .middle, selection: selection, leading: { EmptyView() }, trailing: { EmptyView() })
        }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint("Selects this exclusion")
    }
}

/// The switcher's track: a quiet wash on macOS 26 (the glass is the highlight; glass never stacks on glass),
/// the glass capsule before.
private struct SwitcherTrack: ViewModifier {
    func body(content: Content) -> some View {
        if GlassSupport.isLiquid {
            content
                .background(Capsule().fill(Palette.cream.opacity(0.06)))
                .overlay(Capsule().strokeBorder(Palette.cream.opacity(0.08), lineWidth: 1))
        } else {
            content.glassCapsule()
        }
    }
}
