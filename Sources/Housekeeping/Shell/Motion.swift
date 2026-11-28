import SwiftUI

/// Shared motion vocabulary. Every effect checks `reduceMotionEffective` (system setting or the
/// app's own) and falls back to a static state; nothing animates while idle except the Space Lens
/// spheres' slow float, which only exists on that screen (M25: the working states live in ActivityMotion.swift). (The float is a Core Animation layer animation, `FloatingSphere`: every SwiftUI
/// way of doing it cost 20–40 % of a core while idle, Liquid Glass on a moving sphere as much again.)
enum Motion {
    /// General state changes: selection, layout shifts, entrance springs.
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.90)
    /// Hover lift and press scale (`pressable()`, `hoverLift`).
    static let snappy = Animation.spring(response: 0.26, dampingFraction: 0.90)
    /// Phase changes inside a module (`blurFade`), sidebar collapse, progress fractions.
    static let screen = Animation.timingCurve(0.20, 0.70, 0.25, 1, duration: 0.34)
    /// Sidebar module switch (M26 D7): opacity and a light blur, no scale, over before the hand leaves the mouse.
    /// An ease, not a spring: `smooth(duration:)` settles at about twice its duration (B10: 0.42 s read as 0.9 s).
    static let module = Animation.timingCurve(0.20, 0.75, 0.30, 1, duration: 0.24)
    /// Hover, press and focus tints, thumbnails fading in: quick fades that never lag the pointer.
    static let quick = Animation.easeOut(duration: 0.14)
    /// Scan control feedback: one pass on hover and a short press.
    static let scanSheen = Animation.timingCurve(0.22, 0.62, 0.34, 1, duration: 0.45)
    static let scanPress = Animation.easeOut(duration: 0.10)
    /// A single reflection crossing a glass surface.
    static let reflection = Animation.timingCurve(0.34, 0, 0.24, 1, duration: 0.85)
    /// Count-ups, value reveals, the first draw of a chart, burst rings (M26 D4).
    static let reveal = Animation.easeOut(duration: 1.0)
    /// StatusDisc, sparks, badges: one soft overshoot and done (M26 D4).
    static let pop = Animation.spring(response: 0.44, dampingFraction: 0.78)
    /// Live charts and bars growing in or settling on a new value (M26 D4).
    static let chart = Animation.spring(response: 0.9, dampingFraction: 0.85)
    /// A sparkline's newest sample sliding in at constant speed, then holding still for the rest of the tick (M26 D4).
    static let slide = Animation.linear(duration: 0.4)
    /// The menu-bar disk ring turning while a job runs: one turn every 2.8 s, only while `running` (M26 D4).
    static let orbit = Animation.linear(duration: 2.8).repeatForever(autoreverses: false)
    /// A skeleton row's sweep while its content loads; gone with the row (M26 D4).
    static let shimmer = Animation.easeInOut(duration: 1.6).repeatForever(autoreverses: false)

    /// Runs `change` with `animation`, or without animation when motion is reduced.
    @MainActor
    static func perform(_ reduce: Bool, _ animation: Animation = spring, _ change: () -> Void) {
        if reduce { change() } else { withAnimation(animation, change) }
    }
}

extension AnyTransition {
    /// Screen change: fade, a touch of scale and blur, like content settling behind glass.
    static var blurFade: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: BlurFadeModifier(progress: 0, scale: 0.994),
                                 identity: BlurFadeModifier(progress: 1, scale: 0.994)),
            removal: .modifier(active: BlurFadeModifier(progress: 0, scale: 1),
                               identity: BlurFadeModifier(progress: 1, scale: 1)))
    }

    /// Sidebar module switch (M26 D7): opacity and a light blur, no scale, over `Motion.module`.
    static var moduleFade: AnyTransition {
        .modifier(active: BlurFadeModifier(progress: 0, scale: 1, blur: 3),
                  identity: BlurFadeModifier(progress: 1, scale: 1, blur: 3))
    }
}

extension EnvironmentValues {
    /// False for a module tree the user has already seen this session (M26 D7): `staggeredAppear` shows its content
    /// at once instead of replaying the entrance. Read when the view appears, so phase changes inside still animate.
    @Entry var animateEntrance = true
}

private struct BlurFadeModifier: ViewModifier {
    let progress: Double
    let scale: CGFloat
    var blur: CGFloat = 4
    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .blur(radius: (1 - progress) * blur)
            .scaleEffect(1 - (1 - progress) * (1 - scale))
    }
}

extension View {
    /// Springs in once with a small rise, staggered by `index`.
    func staggeredAppear(_ index: Int) -> some View { modifier(StaggeredAppear(index: index)) }

    /// Lifts slightly with a deeper shadow while the pointer is over it.
    func hoverLift(scale: CGFloat = 1.012) -> some View { modifier(HoverLift(scale: scale)) }
}

private struct StaggeredAppear: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.animateEntrance) private var animateEntrance

    func body(content: Content) -> some View {
        let settled = shown || reduceMotion || !animateEntrance
        content
            .opacity(settled ? 1 : 0)
            .offset(y: settled ? 0 : 8)
            .scaleEffect(settled ? 1 : 0.99)
            .onAppear {
                Motion.perform(settled, Motion.spring.delay(Double(min(index, 6)) * 0.038)) { shown = true }
            }
    }
}

private struct HoverLift: ViewModifier {
    let scale: CGFloat
    @State private var hovering = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(hovering && !reduceMotion ? scale : 1)
            .shadow(color: .black.opacity(hovering ? 0.30 : 0), radius: 26, y: 14)
            .onHover { inside in Motion.perform(reduceMotion, Motion.snappy) { hovering = inside } }
    }
}

/// A byte count that rolls smoothly between values (counts up when it first appears).
struct AnimatedBytes: View, Animatable {
    var value: Double
    var prefix = ""
    var suffix = ""
    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(prefix + Format.bytes(Int64(value.rounded())) + suffix).monospacedDigit()
    }
}

/// Counts up from zero to `bytes` on appear (an `Animatable` roll), then rolls digit by digit to later values (M25).
struct CountingBytes: View {
    let bytes: Int64
    var prefix = ""
    var suffix = ""
    @State private var shown: Double = 0
    @State private var settled = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Group {
            if settled || reduceMotion {
                Text(prefix + Format.bytes(bytes) + suffix).monospacedDigit().rollingNumber(Double(bytes))
            } else {
                AnimatedBytes(value: shown, prefix: prefix, suffix: suffix)
            }
        }
        .onAppear { Motion.perform(reduceMotion, Motion.reveal) { shown = Double(bytes) } }
        .onChange(of: bytes) { _, new in
            guard !settled else { return }
            Motion.perform(reduceMotion, Motion.screen) { shown = Double(new) }
        }
        .task {
            try? await Task.sleep(for: .seconds(1.2))
            shown = Double(bytes)
            settled = true
        }
        .accessibilityLabel(prefix + Format.bytes(bytes) + suffix)
    }
}

/// A rotating comet-tail ring (scanning indicator). The turn is a Core Animation layer animation (`CometRingHost`,
/// M26 P18): a SwiftUI `repeatForever` cost a commit per frame for every spinner on screen. Still under Reduce Motion.
struct CometRing: View {
    let color: Color
    var lineWidth: CGFloat = 6
    var period: Double = 1.4
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        CometRingHost(color: color, lineWidth: lineWidth, period: period, animated: !reduceMotion)
    }
}

/// One expanding ring when a result appears (summary screens).
struct BurstRing: View {
    let color: Color
    @State private var done = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Circle()
            .stroke(color.opacity(0.6), lineWidth: 2)
            .scaleEffect(done ? 1.9 : 0.9)
            .opacity(done || reduceMotion ? 0 : 1)
            .onAppear { Motion.perform(reduceMotion, Motion.reveal.delay(0.15)) { done = true } }
            .allowsHitTesting(false)
    }
}
