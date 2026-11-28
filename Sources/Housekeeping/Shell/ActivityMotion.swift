import HousekeepingCore
import SwiftUI

/// M25: the activity vocabulary. One hero, one spinner, one working label, one rolling number. Every piece checks
/// `reduceMotionEffective`, and each exists only while the work it shows is running: the continuous motion is Core
/// Animation's (M26 P18, `ActivityLayers.swift`), held still under Reduce Motion, and nothing here is mounted on a
/// quiet screen.
///
/// Ideas re-implemented, not copied: the timeline-plus-canvas loop of Vortex (MIT, Paul Hudson) and the expanding
/// ping of Pow (MIT, Emerge Tools); see THIRD_PARTY_NOTICES.md.

/// A fixed glass lens with one reflection to indicate indeterminate work.
struct WorkingHero: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 128
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let highlight = Palette.scanHighlight
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(0.18), .clear], center: .center,
                                     startRadius: size * 0.2, endRadius: size * 0.59))
                .frame(width: size * 1.2, height: size * 1.2)
            Circle()
                .fill(Palette.backgroundDeep)
                .overlay {
                    if !reduceTransparency {
                        Circle().fill(LinearGradient(colors: [tint.opacity(0.34), .clear],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.17), lineWidth: 1)
                }
                .frame(width: size * 0.83, height: size * 0.83)
            Image(systemName: symbol)
                .font(.system(size: size * 0.31, weight: .semibold))
                .foregroundStyle(Palette.cream)
            RadarHost(tint: tint, highlight: highlight, radius: size * 0.46, animated: !reduceMotion)
        }
        .frame(width: size, height: size)
        .preference(key: WorkingLensVisible.self, value: true)
        .accessibilityHidden(true)
    }
}

struct WorkingLensVisible: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// A small comet spinner for every "working" moment (sheets, rows, buttons); it exists only while the work runs.
/// A soft track with a static arc under Reduce Motion.
struct WorkingSpinner: View {
    var size: CGFloat = 14
    var tint: Color = Palette.amber

    var body: some View {
        let lineWidth = max(1.6, size / 7)
        ZStack {
            // Subtle ambient halo
            Circle()
                .stroke(tint.opacity(0.16), lineWidth: lineWidth)
                .shadow(color: tint.opacity(0.35), radius: size * 0.25)
            CometRing(color: tint, lineWidth: lineWidth, period: 1.0)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Working")
    }
}

extension View {
    /// A slow light sweep across a working label ("Measuring…") while it's on screen; the label is replaced by the
    /// value when the work ends, so nothing idles. Plain text under Reduce Motion.
    func workingText(_ active: Bool = true) -> some View { modifier(WorkingText(active: active)) }

    /// A figure that rolls to its new value (`numericText`), static under Reduce Motion.
    func rollingNumber(_ value: Double) -> some View { modifier(RollingNumber(value: value)) }
}

private struct WorkingText: ViewModifier {
    let active: Bool
    @State private var phase: CGFloat = -0.6
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if active && !reduceMotion {
                GeometryReader { geometry in
                    LinearGradient(
                        colors: [.clear, Palette.cream.opacity(0.25), .white.opacity(0.85), Palette.cream.opacity(0.25), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: geometry.size.width * 0.5)
                    .offset(x: phase * geometry.size.width)
                }
                .mask { content }
                .allowsHitTesting(false)
                .onAppear {
                    withAnimation(Motion.shimmer) { phase = 1.1 }
                }
                .onDisappear { phase = -0.6 } // re-arm: the same label can start working again later
            }
        }
    }
}

private struct RollingNumber: ViewModifier {
    let value: Double
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .identity : .numericText(value: value))
            .animation(reduceMotion ? nil : .snappy, value: value)
    }
}

/// A spinner and a short working label ("Putting back…") that takes a button's title while its action runs. The
/// button itself stays, disabled, so VoiceOver keeps the control; the font comes from the context.
struct WorkingLabel: View {
    let text: String
    var tint: Color = Palette.amber

    init(_ text: String, tint: Color = Palette.amber) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: Metrics.inset) {
            WorkingSpinner(size: 12, tint: tint).accessibilityHidden(true)
            Text(text).workingText()
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// "12 of 40" under a progress bar. `latest` reads the live count from the model; the figure settles at most eight
/// times a second (research §2: frequent changes get no motion) and rolls digit by digit, so a fast run of small
/// files reads as counting, not strobing. The loop lives only as long as the acting screen.
struct RollingCount: View {
    let total: Int
    let latest: () -> Int
    @State private var shown = 0

    var body: some View {
        Text("\(shown.formatted()) of \(total.formatted())")
            .monospacedDigit()
            .rollingNumber(Double(shown))
            .task {
                while !Task.isCancelled {
                    let now = latest()
                    if now != shown { shown = now }
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
    }
}

/// Shows `read()` at most once per `every` (4 Hz by default, M25's `found` cadence) in a view of its own, so a model
/// written ten times a second (`itemsVisited`) doesn't re-run the whole scanning screen per write (M26 P23). The
/// read is not observed: the loop lives only as long as the view, like `RollingCount`.
struct Sampled<Value: Equatable, Content: View>: View {
    var every: Duration = .milliseconds(250)
    let read: () -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?

    init(every: Duration = .milliseconds(250), _ read: @escaping () -> Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.every = every
        self.read = read
        self.content = content
    }

    var body: some View {
        content(value ?? read())
            .task {
                while !Task.isCancelled {
                    let now = read()
                    if now != value { value = now }
                    try? await Task.sleep(for: every)
                }
            }
    }
}

/// The folder being read, under a scanning title: "Preparing" with a light sweep until the first path, then the
/// path, sampled at most ~8 times a second with a crossfade (M25: frequent changes get no motion). Its own small
/// view, so the rest of the screen holds still (P23).
struct ScanPathLabel: View {
    let roots: Roots
    let read: () -> String
    var maxWidth: CGFloat = 540
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Sampled(every: .milliseconds(120), read) { path in
            HStack(spacing: 7) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Palette.amber)
                        .frame(width: 5, height: 5)
                        .shadow(color: Palette.amber.opacity(0.85), radius: 3)
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.cream.opacity(0.75))
                }
                Group {
                    if path.isEmpty {
                        Text("Preparing…").workingText()
                    } else {
                        Text(Format.path(path, roots: roots)).contentTransition(.opacity)
                    }
                }
                .font(TypeScale.mono)
                .foregroundStyle(Palette.cream.opacity(0.90))
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Palette.backgroundBottom.opacity(0.60))
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.20), Palette.cream.opacity(0.06)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                    )
            )
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            .frame(maxWidth: maxWidth)
            .animation(reduceMotion ? nil : Motion.quick, value: path)
            .accessibilityLabel("Current folder")
            .accessibilityValue(path)
        }
    }
}
