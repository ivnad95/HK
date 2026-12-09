import AppKit
import HousekeepingCore
import SwiftUI

// Shared pieces of the disk-space views (M14D): rolling figures, the "+1.2 GB" change badge, the clean summaries'
// Trash line, and the visibility report that lets the shared monitor pause while nothing shows it.

/// Bytes at disk-space precision ("58.4 GB") that roll to new values; counts up from zero on appear when `countUp`.
/// Static under Reduce Motion.
struct RollingDiskBytes: View {
    let bytes: Int64
    var prefix = ""
    var suffix = ""
    @State private var shown: Double
    @Environment(\.reduceMotionEffective) private var reduceMotion
    private let countUp: Bool

    init(bytes: Int64, prefix: String = "", suffix: String = "", countUp: Bool = false) {
        self.bytes = bytes
        self.prefix = prefix
        self.suffix = suffix
        self.countUp = countUp
        _shown = State(initialValue: countUp ? 0 : Double(bytes))
    }

    var body: some View {
        DiskBytesText(value: reduceMotion ? Double(bytes) : shown, prefix: prefix, suffix: suffix)
            .onAppear {
                guard countUp else { return }
                Motion.perform(reduceMotion, Motion.reveal) { shown = Double(bytes) }
            }
            .onChange(of: bytes) { _, new in Motion.perform(reduceMotion, Motion.chart) { shown = Double(new) } }
            .accessibilityLabel(prefix + DiskSpaceFormat.bytes(bytes) + suffix)
    }
}

private struct DiskBytesText: View, Animatable {
    var value: Double
    let prefix: String
    let suffix: String

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(prefix + DiskSpaceFormat.bytes(Int64(value.rounded())) + suffix).monospacedDigit()
    }
}

/// "+1.2 GB" / "−300 MB": free space just changed by at least 50 MB. The figure rolls up from zero as it appears
/// (static under Reduce Motion); a new change rolls again.
struct DiskChangeBadge: View {
    let blip: DiskSpaceBlip
    var compact = false
    @State private var shown = 0.0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let gained = blip.delta > 0
        let tint = gained ? Palette.mint : Palette.cream
        DiskChangeText(value: reduceMotion ? Double(blip.delta) : shown)
            .font(compact ? TypeScale.badge : TypeScale.micro)
            .fontDesign(.rounded)
            .foregroundStyle(gained ? Palette.mint : Palette.cream.opacity(0.85))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, compact ? 5 : 7)
            .padding(.vertical, compact ? 1.5 : 2.5)
            .background(Capsule().fill(tint.opacity(gained ? 0.18 : 0.12)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
            .onAppear { Motion.perform(reduceMotion, Motion.reveal) { shown = Double(blip.delta) } }
            .onChange(of: blip) { _, new in Motion.perform(reduceMotion, Motion.chart) { shown = Double(new.delta) } }
            .accessibilityElement()
            .accessibilityLabel(gained ? "\(blip.text) more free space" : "\(blip.text) less free space")
            .help(gained ? "Free space just went up by \(blip.text)" : "Free space just went down by \(blip.text.dropFirst())")
    }
}

private struct DiskChangeText: View, Animatable {
    var value: Double

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(DiskSpaceFormat.change(Int64(value.rounded()))).monospacedDigit()
    }
}

extension AnyTransition {
    /// The change badge pops in and fades away.
    static var diskBlip: AnyTransition {
        .asymmetric(insertion: .scale(scale: 0.6).combined(with: .opacity), removal: .opacity)
    }
}

/// The clean summaries' Trash line. Moving to the Trash frees nothing until the Trash is emptied, so after a clean
/// this says how much the Trash now holds: it re-measures when it appears, then follows later changes (emptied in
/// Finder or from the sidebar, Undo). "12.3 GB in the Trash, empty it to free the space".
struct TrashFreeNote: View {
    var ink: Color = Palette.secondary
    var font: Font = TypeScale.body
    @Environment(AppModel.self) private var model
    @State private var measured = false

    var body: some View {
        let trash = measured ? model.diskSpace.trash : nil
        let locked = trash?.state == .needsFullDiskAccess
        HStack(alignment: .firstTextBaseline, spacing: Metrics.inset) {
            Image(systemName: locked ? "lock" : "trash")
                .imageScale(.small)
                .accessibilityHidden(true)
            if let trash, trash.isMeasured, trash.items > 0, trash.bytes > 0 {
                RollingDiskBytes(bytes: trash.bytes, suffix: " in the \(TrashWording.name), empty it to free the space", countUp: true)
            } else if let trash {
                Text(TrashUsage.summaryLine(trash))
            } else {
                Text("Measuring the \(TrashWording.name)…").workingText()
            }
        }
        .font(font)
        .foregroundStyle(locked ? Palette.warning : ink)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            await model.diskSpace.refresh(trash: true)
            measured = true
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Tells the shared disk monitor this view is on screen in a visible window: its 30 s refresh runs only while
    /// at least one such view is (a closed, minimised, hidden or fully covered window counts as not visible).
    func reportsDiskSpaceVisibility(_ space: DiskSpaceModel, as consumer: String) -> some View {
        modifier(DiskSpaceVisibility(space: space, consumer: consumer))
    }
}

private struct DiskSpaceVisibility: ViewModifier {
    let space: DiskSpaceModel
    let consumer: String
    /// Two copies of the same view (two windows) count separately.
    @State private var instance = UUID().uuidString

    func body(content: Content) -> some View {
        let name = consumer + "#" + instance
        content.background(WindowVisibilityReader { [space] visible in space.setVisible(visible, consumer: name) })
    }
}

/// Reports whether its window is on screen and not covered (occlusion state), and false once it leaves the window.
private struct WindowVisibilityReader: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    static func dismantleNSView(_ view: ReaderView, coordinator: ()) { view.report(false) }

    final class ReaderView: NSView {
        var onChange: (@MainActor (Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []
        private var reported: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else {
                report(false)
                return
            }
            let names: [Notification.Name] = [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification,
                                              NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification]
            for name in names {
                let closing = name == NSWindow.willCloseNotification
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.check(closing: closing) }
                })
            }
            check(closing: false)
        }

        private func check(closing: Bool) {
            guard let window, !closing else {
                report(false)
                return
            }
            report(window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible))
        }

        func report(_ visible: Bool) {
            guard visible != reported else { return }
            reported = visible
            onChange?(visible)
        }
    }
}
