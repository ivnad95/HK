import SwiftUI

/// M25: one-shot beats. Each runs once on a change and then holds still; none repeats, so a quiet screen costs nothing.
/// Ideas re-implemented, not copied: Pow's shine and shake (MIT, Emerge Tools), Vortex's spark preset (MIT, Paul
/// Hudson); see THIRD_PARTY_NOTICES.md.

/// A light band that crosses a progress fill once per step: animate `phase` from n to n + 1 and the band travels
/// left to right; at rest (a whole number) it is off-screen. Nothing loops.
struct SweepBand: View, Animatable {
    var phase: Double

    nonisolated var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    var body: some View {
        let fraction = phase - phase.rounded(.down)
        GeometryReader { geometry in
            LinearGradient(colors: [.clear, Palette.cream.opacity(0.5), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: geometry.size.width * 0.45)
                .offset(x: (fraction * 1.45 - 0.45) * geometry.size.width)
                .opacity(fraction == 0 ? 0 : 1)
        }
        .allowsHitTesting(false)
    }
}

extension View {
    /// One short horizontal shake (0.35 s) each time `trigger` changes: a failure arrived. Still under Reduce Motion.
    func shake(on trigger: some Equatable) -> some View { modifier(Shake(trigger: trigger)) }
}

private struct Shake<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func body(content: Content) -> some View {
        let reach: Double = reduceMotion ? 0 : 1
        content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { content, offset in
            content.offset(x: offset)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(-6 * reach, duration: 0.07)
                CubicKeyframe(5 * reach, duration: 0.07)
                CubicKeyframe(-3 * reach, duration: 0.07)
                CubicKeyframe(0, duration: 0.14)
            }
        }
    }
}

/// Twelve sparks fly out once (0.8 s) when something succeeds, then the view goes quiet: its timeline pauses.
/// Nothing under Reduce Motion.
struct SparkBurst: View {
    let tint: Color
    var size: CGFloat = 88
    @State private var start = Date.distantFuture
    @State private var done = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    private static let life = 0.8

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: done || reduceMotion)) { context in
            Canvas { canvas, canvasSize in
                let age = context.date.timeIntervalSince(start) / Self.life
                guard age >= 0, age < 1 else { return }
                let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                let eased = 1 - pow(1 - age, 3)
                for index in 0..<12 {
                    let angle = Double(index) / 12 * 2 * .pi - .pi / 2
                    let distance = size * (0.45 + 0.65 * eased)
                    let point = CGPoint(x: center.x + cos(angle) * distance,
                                        y: center.y + sin(angle) * distance + 26 * age * age)
                    let dot = CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)
                    let color = index.isMultiple(of: 2) ? tint : Palette.amber
                    canvas.fill(Path(ellipseIn: dot), with: .color(color.opacity(1 - age)))
                }
            }
        }
        .frame(width: size * 2.4, height: size * 2.4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            guard !reduceMotion else { done = true; return }
            start = Date()
            try? await Task.sleep(for: .seconds(Self.life + 0.1))
            done = true
        }
    }
}

extension View {
    /// One failure shake as a fresh failure screen arrives: `shake(on:)` fires on a change, and a screen that is new
    /// has none yet, so the trigger flips 450 ms after appearing, once the screen's own transition has settled.
    /// Still under Reduce Motion (the shake checks it).
    func shakeOnArrival(_ active: Bool = true) -> some View { modifier(ShakeOnArrival(active: active)) }
}

private struct ShakeOnArrival: ViewModifier {
    let active: Bool
    @State private var arrived = false

    func body(content: Content) -> some View {
        content.shake(on: arrived).task {
            guard active else { return }
            try? await Task.sleep(for: .milliseconds(450)) // after the screen's own blurFade (Motion.screen)
            arrived = true
        }
    }
}
