import AppKit
import SwiftUI

/// Pins the menu-bar window to Housekeeper's dark look and reports when it's on screen.
///
/// Why: the `MenuBarExtra` window follows the *system* appearance and doesn't take `preferredColorScheme` from its
/// content, so in light mode the glass turned pale and the cream text vanished. Setting the hosting window's
/// `NSAppearance` makes every layer dark: the window's own backdrop, AppKit materials and Liquid Glass. It is
/// re-applied each time the window shows, in case the system resets it.
struct CompanionWindowReader: NSViewRepresentable {
    /// False only for the fixture control run (`CompanionPin`).
    var pinsDark = true
    let onVisibilityChange: @MainActor (Bool) -> Void
    /// Receives a probe the sampling loop can call to double-check the window is still on screen.
    var onReady: @MainActor (@escaping @MainActor () -> Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.pinsDark = pinsDark
        view.onVisibilityChange = onVisibilityChange
        onReady { [weak view] in view?.isWindowVisible ?? false }
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onVisibilityChange = onVisibilityChange
    }

    final class ReaderView: NSView {
        var onVisibilityChange: (@MainActor (Bool) -> Void)?
        var pinsDark = true
        private var observers: [NSObjectProtocol] = []

        /// Observers are removed when the view leaves its window (before it can be released).
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else {
                report(false)
                return
            }
            if pinsDark { CompanionWindowReader.pinDark(window) }
            let names: [Notification.Name] = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification,
                                              NSWindow.didResignKeyNotification, NSWindow.willCloseNotification]
            for name in names {
                let closing = name == NSWindow.willCloseNotification
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.windowChanged(closing: closing) }
                })
            }
            windowChanged(closing: false)
        }

        /// Whether the window is ordered in (the menu-bar window is ordered out when it closes). Also used by the
        /// sampling loop as a second check.
        var isWindowVisible: Bool { window?.isVisible ?? false }

        /// Checks now and once more shortly after: window notifications can arrive just before the window is
        /// ordered in or out (e.g. resigning key as the menu-bar window closes).
        private func windowChanged(closing: Bool) {
            if pinsDark, let window { CompanionWindowReader.pinDark(window) }
            report(!closing && isWindowVisible)
            guard !closing else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.report(self.isWindowVisible)
                }
            }
        }

        /// Reports every check; the receiver ignores repeats (so a loop stopped by its own probe restarts on the
        /// next open).
        private func report(_ visible: Bool) {
            onVisibilityChange?(visible)
        }
    }

    static func pinDark(_ window: NSWindow) {
        guard window.appearance?.name != .darkAqua else { return }
        window.appearance = NSAppearance(named: .darkAqua)
    }
}

/// Whether the menu-bar content pins itself dark. Always on; development builds turn it off for the fixture
/// control run (`HK_STANDIN_UNPINNED=1` with HK_ROOT), which shows what the window looks like if the pin ever fails.
enum CompanionPin {
    static func isOn(_ model: AppModel) -> Bool {
#if HOUSEKEEPER_DEV
        !(model.roots.isOverridden && ProcessInfo.processInfo.environment["HK_STANDIN_UNPINNED"] == "1")
#else
        true
#endif
    }
}

extension View {
    /// SwiftUI's side of the dark pin (materials, controls), when `on`.
    @ViewBuilder
    func companionDarkScheme(_ on: Bool) -> some View {
        if on { environment(\.colorScheme, .dark) } else { self }
    }
}

private struct CompanionPresentedKey: EnvironmentKey {
    static let defaultValue = true
}

private struct CompanionOpenCountKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    /// True while the menu-bar window is on screen; the entrance replays each time it opens.
    var companionPresented: Bool {
        get { self[CompanionPresentedKey.self] }
        set { self[CompanionPresentedKey.self] = newValue }
    }

    /// Counts window opens; hero numbers and rings use it as their identity so they count up again on each open.
    var companionOpenCount: Int {
        get { self[CompanionOpenCountKey.self] }
        set { self[CompanionOpenCountKey.self] = newValue }
    }
}

extension View {
    /// Springs in with a small rise each time the menu-bar window opens, staggered by `index`.
    func companionEntrance(_ index: Int) -> some View { modifier(CompanionEntrance(index: index)) }
}

/// Like `staggeredAppear`, but replays on every open: the menu-bar window keeps its views between opens.
/// Hidden again only while the window is off screen, so nothing visible ever blinks.
private struct CompanionEntrance: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.companionPresented) private var presented
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func body(content: Content) -> some View {
        let visible = shown || reduceMotion
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 16)
            .scaleEffect(visible ? 1 : 0.965, anchor: .top)
            .onAppear { if presented { appear() } }
            .onChange(of: presented) { _, isPresented in
                if isPresented { appear() } else { shown = false }
            }
    }

    private func appear() {
        Motion.perform(reduceMotion, Motion.spring.delay(Double(min(index, 8)) * 0.045)) {
            shown = true
        }
    }
}

/// Keeps the menu-bar window exactly the height of its content, shrinking as well as growing (M25). `MenuBarExtra`'s
/// window grows with the content but keeps the tallest height it has seen, which left an empty band under a short
/// tab (Drives after Clean). The top edge stays put, as a menu-bar window's should.
struct CompanionWindowSizer: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> SizerView { SizerView() }

    func updateNSView(_ view: SizerView, context: Context) {
        view.target = height
        view.scheduleApply()
    }

    final class SizerView: NSView {
        var target: CGFloat = 0
        /// M26 (P13): a height change inside this much of the last `setFrame` waits for the height to settle.
        static let settle: Duration = .milliseconds(50)
        private var pending: Task<Void, Never>?
        private var appliedAt: ContinuousClock.Instant?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        /// M26 (P13): the first change of a run applies at once (a tab switch or an open never waits), the ones that
        /// follow within `settle` of a `setFrame` coalesce into one more, after the last of them. A tab-switch spring
        /// used to resize the window on every animation frame; now it's two `setFrame`s. The window still ends exactly
        /// the height of its content (M25): the trailing apply uses the final `target`.
        func scheduleApply() {
            pending?.cancel()
            if let appliedAt, ContinuousClock.now - appliedAt < Self.settle {
                pending = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: Self.settle)
                    guard !Task.isCancelled else { return }
                    self?.apply()
                }
            } else {
                pending = Task { @MainActor [weak self] in self?.apply() }   // after SwiftUI's own layout pass, never inside it
            }
        }

        func apply() {
            guard target > 0, let window, let content = window.contentView else { return }
            let current = content.frame.height
            guard abs(current - target) > 1 else { return }
            var frame = window.frame
            let top = frame.maxY
            frame.size.height += target - current
            frame.origin.y = top - frame.size.height
            appliedAt = .now
            window.setFrame(frame, display: true)
        }
    }
}
