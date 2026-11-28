import HousekeepingCore
import SwiftUI

/// A live chart with a soft area fill and a glowing head, drawn in a single lightweight `Canvas` pass.
struct Sparkline: View {
    let history: SampleHistory
    let tint: Color
    /// A fixed top of the scale (memory: 1.0), or nil to follow the peak.
    var ceiling: Double?
    /// The smallest automatic top, so idle noise stays flat.
    var minimumCeiling: Double = 1

    var body: some View {
        let values = history.values
        let capacity = history.capacity
        let sequence = history.sequence
        let top = ceiling ?? max(history.peak * 1.2, minimumCeiling)

        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            // A faint baseline across the full width, so a chart that's still filling doesn't look empty.
            context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)),
                         with: .color(tint.opacity(0.16)))

            guard values.count >= 2 else { return }
            let inset: CGFloat = 2.5
            let step = (rect.width - inset) / CGFloat(max(capacity - 2, 1))
            let height = max(rect.height - inset * 2, 0)
            let head = Double(sequence)
            let firstNumber = sequence - values.count + 1

            var line = Path()
            var firstPoint = CGPoint.zero
            var lastPoint = CGPoint.zero

            for (index, value) in values.enumerated() {
                let age = head - Double(firstNumber + index)
                let fraction = top > 0 ? min(max(value / top, 0), 1) : 0
                let point = CGPoint(
                    x: rect.maxX - inset - CGFloat(age) * step,
                    y: rect.minY + inset + height * (1 - CGFloat(fraction))
                )
                if index == 0 {
                    firstPoint = point
                    line.move(to: point)
                } else {
                    let mid = (lastPoint.x + point.x) / 2
                    line.addCurve(to: point,
                                  control1: CGPoint(x: mid, y: lastPoint.y),
                                  control2: CGPoint(x: mid, y: point.y))
                }
                lastPoint = point
            }

            var area = line
            area.addLine(to: CGPoint(x: lastPoint.x, y: rect.maxY))
            area.addLine(to: CGPoint(x: firstPoint.x, y: rect.maxY))
            area.closeSubpath()

            context.fill(area, with: .linearGradient(
                Gradient(colors: [tint.opacity(0.34), tint.opacity(0.02)]),
                startPoint: CGPoint(x: 0, y: rect.minY),
                endPoint: CGPoint(x: 0, y: rect.maxY)
            ))
            context.stroke(line, with: .color(tint.opacity(0.22)),
                           style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
            context.stroke(line, with: .color(tint),
                           style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

            context.fill(Path(ellipseIn: CGRect(x: lastPoint.x - 5.5, y: lastPoint.y - 5.5, width: 11, height: 11)),
                         with: .color(tint.opacity(0.3)))
            context.fill(Path(ellipseIn: CGRect(x: lastPoint.x - 2.5, y: lastPoint.y - 2.5, width: 5, height: 5)),
                         with: .color(tint))
        }
        .accessibilityHidden(true)
    }
}

/// A circular gauge with a gradient arc that sweeps to `fraction` when it appears and glides to new values.
/// `busy` adds a comet orbiting inside it, only while work runs.
struct UsageRing: View {
    let fraction: Double
    let tint: Color
    var lineWidth: CGFloat = 8
    var busy = false
    @State private var shown = 0.0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let value = reduceMotion ? fraction : shown
        ZStack {
            Circle().stroke(Palette.cream.opacity(0.09), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(value, 1)))
                .stroke(AngularGradient(colors: [tint.opacity(0.45), tint], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360 * max(value, 0.02))),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.55), radius: 6)
            if busy {
                CometRing(color: Palette.amber, lineWidth: 2.5)
                    .padding(lineWidth + 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: busy)
        .onAppear { Motion.perform(reduceMotion, Motion.chart.delay(0.15)) { shown = fraction } }
        .onChange(of: fraction) { _, new in Motion.perform(reduceMotion, Motion.chart) { shown = new } }
        .accessibilityHidden(true)
    }
}

/// One stacked bar of parts (memory: app, wired, compressed, cached) over a quiet track.
struct CompositionBar: View {
    struct Part: Identifiable {
        let id: String
        let fraction: Double
        let color: Color
    }

    let parts: [Part]
    @State private var grown = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let visible = parts.filter { $0.fraction > 0 }
            let gaps = CGFloat(max(visible.count - 1, 0)) * 2
            let usable = max(geometry.size.width - gaps, 0)
            HStack(spacing: Metrics.pair) {
                ForEach(visible) { part in
                    Capsule()
                        .fill(part.color.gradient)
                        .frame(width: max(3, usable * CGFloat(min(part.fraction, 1)) * (grown || reduceMotion ? 1 : 0)))
                        .shadow(color: part.color.opacity(0.35), radius: 3)
                }
                Spacer(minLength: 0)
            }
            .background(Capsule().fill(Palette.cream.opacity(0.08)))
            .animation(reduceMotion ? nil : Motion.chart, value: parts.map(\.fraction))
        }
        .frame(height: 8)
        .onAppear { Motion.perform(reduceMotion, Motion.chart.delay(0.2)) { grown = true } }
        .accessibilityHidden(true)
    }
}

/// Bytes per second, rolling only on significant shifts to avoid per-frame formatter work on passive ticks.
struct RollingRate: View {
    let bytesPerSecond: Double?

    var body: some View {
        Group {
            if let bytesPerSecond {
                Text(Format.rate(bytesPerSecond))
                    .monospacedDigit()
                    .gatedRollingNumber(bytesPerSecond, minimumDelta: 102_400, relativeThreshold: 0.25)
            } else {
                Text("—").foregroundStyle(CompanionInk.muted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

extension Format {
    /// Memory sizes in binary units, matching "48 GB installed".
    static func memory(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .memory)
    }
}
