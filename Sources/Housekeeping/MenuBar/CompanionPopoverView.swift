import AppKit
import HousekeepingCore
import SwiftUI

/// The menu-bar window's content with the app's look: the opaque backdrop, dark pin, accent tint and Reduce Motion.
/// Hosted by the menu-bar extra (`CompanionMenuContent`) and, for fixture screenshots, by `CompanionStandIn`.
///
/// Legibility doesn't depend on the dark pin any more (M13): the backdrop, cards, buttons and text colours are all
/// drawn by us, opaque, so a light system appearance or a light desktop can't wash them out. The pin stays for what
/// the system draws itself (scroll indicators, focus rings, tooltips): `CompanionWindowReader` sets the
/// window's `NSAppearance` and `companionDarkScheme` the SwiftUI colour scheme.
struct CompanionPopoverHost: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        Group {
            if let companion = model.companion {
                CompanionPopoverView(companion: companion)
                    .environment(\.companionPresented, companion.isPresented)
                    .environment(\.companionOpenCount, companion.openCount)
                    .background(CompanionWindowReader(
                        pinsDark: CompanionPin.isOn(model),
                        onVisibilityChange: { visible in companion.windowVisibilityChanged(visible) },
                        onReady: { probe in companion.live.windowIsVisible = probe }))
            } else {
                Text("The menu-bar companion isn't running.").padding(Metrics.block)
            }
        }
        // Top-aligned and filling the window, so the backdrop covers all of it even while the window is taller than
        // the content (it resizes a moment after the content changes); nothing behind ever shows through.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(CompanionBackdrop())
        .tint(Palette.freeAction)
        .foregroundStyle(CompanionInk.primary)
        .environment(model)
        .environment(\.reduceMotionEffective, systemReduceMotion || model.settings.reduceMotion)
        .companionDarkScheme(CompanionPin.isOn(model))
    }
}

struct CompanionPopoverView: View {
    let companion: CompanionModel
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.reduceMotionEffective) private var reduceMotion
    /// Only for the `overflows` decision; the window's height comes from the content's ideal size, not from this.
    @State private var contentHeight: CGFloat = 0
    /// The whole panel's height (content capped at the screen): the window is kept exactly this tall (M25).
    @State private var panelHeight: CGFloat = 0

    static let width: CGFloat = 360
    static let gap: CGFloat = 14
    static let fade: CGFloat = 22
    static let fadeColor = Color(hex: 0x081A1C)

    private var overflows: Bool { contentHeight > maxHeight }

    var body: some View {
        let rows = model.settings.menuBar
        let alerts = model.settings.notifications
        ScrollView(.vertical) {
            VStack(spacing: Self.gap) {
                // Header and tab bar are there at once (no entrance): the top of the window never looks empty.
                CompanionHeader(companion: companion)
                if model.windowWorkActive {
                    Label("HouseKeeper is working", systemImage: "circle.fill")
                        .font(TypeScale.captionStrong).foregroundStyle(Palette.mint)
                }
                // M20: three tabs instead of one long column. Live: the vitals grid and the selected detail.
                let drives = rows.showDrives ? (companion.status?.drives.count ?? 0) : 0
                CompanionTabBar(vitals: companion.live.vitals, drives: drives)
                let tab = companion.live.vitals.shownTab(drives: drives)
                // The content moves with the tab capsule: one blur-fade per tab, overlapped in a ZStack so the footer
                // follows the new height instead of jumping below both. Instant under Reduce Motion (animation nil).
                ZStack(alignment: .top) {
                    Group {
                        switch tab {
                        case .live:
                            CompanionLiveTab(companion: companion, rows: rows).companionEntrance(2)
                        case .clean:
                            // Three cards: a VStack of its own, since the ZStack would overlap them.
                            VStack(spacing: Self.gap) { cleanTab(rows: rows, alerts: alerts) }
                        case .drives:
                            // M25: every drive in one place: the startup disk first, then the external ones.
                            VStack(spacing: Self.gap) {
                                CompanionStartupDiskCard(space: model.diskSpace).companionEntrance(2)
                                CompanionDrivesCard(companion: companion, drives: companion.status?.drives).companionEntrance(3)
                            }
                        }
                    }
                    .id(tab)
                    .transition(.blurFade)
                }
                CompanionFooter(companion: companion)
            }
            .padding(Self.gap)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { contentHeight = $0 })
            // Room for the fade below, so the footer clears it at the end of the scroll.
            .padding(.bottom, overflows ? Self.fade : 0)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(overflows ? .automatic : .never)
        // The scroll view takes its content's height (`fixedSize`), capped at the screen; the window follows it
        // in the same layout pass, so there's no 720 pt guess and no empty band under a short tab.
        .frame(width: Self.width)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { panelHeight = $0 })
        .background(CompanionWindowSizer(height: panelHeight))
        .overlay(alignment: .bottom) {
            if overflows {
                // Says "there's more below" when the window is capped at the screen's height. Painted in the
                // backdrop's colour (not a transparency mask), so nothing behind the window shows through.
                LinearGradient(colors: [Self.fadeColor.opacity(0), Self.fadeColor.opacity(0.94)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.fade)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: rows)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: companion.live.vitals.tab)
        .onAppear { companion.openMainWindowAction = openWindow }
    }

    /// Disk with Safe junk, Quick Actions and the Trash.
    @ViewBuilder private func cleanTab(rows: MenuBarSettings, alerts: NotificationSettings) -> some View {
        if rows.showFreeSpace {
            CompanionDiskCard(space: model.diskSpace, alertBelow: alerts.lowDiskSpace ? alerts.lowDiskThresholdBytes : nil,
                              cleaner: companion.cleaner)
                .companionEntrance(2)
        }
        if rows.showQuickActions {
            CompanionActionsCard(actions: companion.quickActions, live: companion.live).companionEntrance(3)
        }
        if rows.showTrash {
            CompanionTrashCard(trash: companion.status?.trash,
                               alertAbove: alerts.trashTooLarge ? alerts.trashThresholdBytes : nil)
                .companionEntrance(4)
        }
    }

    /// The window never grows past the screen (it scrolls instead).
    private var maxHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 900
        return max(420, screen - 24)
    }
}

private struct CompanionHeader: View {
    let companion: CompanionModel
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @State private var turns = 0.0

    var body: some View {
        HStack(spacing: Metrics.control) {
            BrandMark(side: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("HouseKeeper").font(TypeScale.headline).foregroundStyle(CompanionInk.primary)
                    .accessibilityAddTraits(.isHeader)
                Text(updated).font(TypeScale.caption).monospacedDigit().foregroundStyle(CompanionInk.secondary)
                    .contentTransition(.opacity)
                    .workingText(companion.status == nil) // "Checking your Mac…" until the first reading
            }
            Spacer()
            HStack(spacing: Metrics.compact) {
                if let update = companion.availableUpdate {
                    CompanionIconButton(symbol: "sparkles", label: "Update v\(update.version) Ready") {
                        companion.openUpdateSheet()
                    }
                    .foregroundStyle(Palette.accentCyan)
                }
                CompanionIconButton(symbol: "arrow.clockwise", label: "Refresh") {
                    Motion.perform(reduceMotion, Motion.screen) { turns += 1 }
                    Task { await companion.refresh(remeasureTrash: true) }
                }
                .rotationEffect(.degrees(turns * 360))
                CompanionIconButton(symbol: "gearshape", label: "Settings") {
                    companion.openSettingsPage()
                }
            }
        }
        .padding(.horizontal, Metrics.pair)
    }

    private var updated: String {
        guard let status = companion.status else { return "Checking your Mac…" }
        return "Updated at " + status.takenAt.formatted(date: .omitted, time: .shortened)
    }
}

/// Run Smart Care (the window's primary action), last run, open the window, quit.
private struct CompanionFooter: View {
    let companion: CompanionModel
    @Environment(AppModel.self) private var model
    @State private var taps = 0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(spacing: Metrics.control) {
            Button {
                taps += 1
                companion.runSmartCare(host: model)
            } label: {
                Label {
                    Text("Run Smart Care")
                } icon: {
                    Image(systemName: "sparkles").symbolEffect(.bounce, value: reduceMotion ? 0 : taps)
                }
            }
            .buttonStyle(CompanionPrimaryButtonStyle())
            .help("Opens HouseKeeper and starts a Smart Care scan. Nothing is removed without your review.")
            Text(lastRun)
                .font(TypeScale.caption.weight(.medium))
                .foregroundStyle(CompanionInk.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metrics.inset)
            HStack(spacing: Metrics.inset) {
                Button("Open HouseKeeper") { companion.showMainWindow() }
                    .buttonStyle(LinkButtonStyle())
                Spacer(minLength: 8)
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(LinkButtonStyle())
                    .help("Quit HouseKeeper")
            }
            .font(TypeScale.caption.weight(.medium))
            .padding(.horizontal, Metrics.inset)
        }
        .padding(.top, Metrics.pair)
    }

    private static let lastRunFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter
    }()

    private var lastRun: String {
        guard let date = model.settings.lastSmartCare else { return "Smart Care hasn't run yet" }
        return "Last run " + Self.lastRunFormatter.localizedString(for: date, relativeTo: Date())
    }
}
