import AppKit
import SwiftUI

/// Horizontal optical wave field driven strictly by real measured progress and active state.
/// Suspends animation automatically under Reduce Motion or when the application is inactive.
struct OpticalWaveScanner: View {
    let symbol: String
    let tint: Color
    var progress: Double? = nil
    var side: CGFloat = 152

    var body: some View {
        HorizontalOpticalWaveField(
            tint: tint,
            progress: progress,
            height: max(76, side * 0.72),
            maxWidth: side * 2.35
        )
        .frame(minWidth: min(side * 1.35, 220), maxWidth: side * 2.35)
        .preference(key: WorkingLensVisible.self, value: true)
        .accessibilityHidden(true)
    }
}

/// Wide sculpted glass optical viewport containing translucent harmonic waves and signal bars.
struct HorizontalOpticalWaveField: View {
    let tint: Color
    var progress: Double? = nil
    var height: CGFloat = 92
    var maxWidth: CGFloat = 280

    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var appActive = NSApp.isActive

    var body: some View {
        let active = !reduceMotion && appActive
        let clampedProgress = progress.map { min(1, max(0, $0)) }
        let cornerRadius = height * 0.28
        let viewport = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            // Smoked-teal sculpted glass viewport
            viewport
                .fill(
                    opaque
                        ? AnyShapeStyle(Palette.backgroundBottom)
                        : AnyShapeStyle(LinearGradient(
                            colors: [Palette.backgroundTop.opacity(0.68), Palette.backgroundDeep.opacity(0.92)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                )

            if !opaque {
                viewport
                    .fill(RadialGradient(
                        colors: [Palette.pool.opacity(0.20), tint.opacity(0.16), .clear],
                        center: .center,
                        startRadius: 8,
                        endRadius: maxWidth * 0.58
                    ))
            }

            // Multi-layered harmonic waves + diagnostic signal bars (zero frames when paused)
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { context in
                let phase = active ? context.date.timeIntervalSinceReferenceDate : 0
                Canvas { graphics, size in
                    drawSignalBars(in: &graphics, size: size, phase: phase, progress: clampedProgress)
                    drawHarmonicWaves(in: &graphics, size: size, phase: phase, progress: clampedProgress)
                    if let clampedProgress {
                        drawProgressBeam(in: &graphics, size: size, progress: clampedProgress)
                    }
                }
            }
            .clipShape(viewport)

            // Crisp optical glass rim
            viewport
                .strokeBorder(
                    LinearGradient(
                        colors: [Palette.cream.opacity(0.32), tint.opacity(0.28), Palette.pool.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )

            if !opaque {
                viewport
                    .inset(by: 1.5)
                    .strokeBorder(Palette.cream.opacity(0.08), lineWidth: 0.75)
            }

        }
        .frame(maxWidth: maxWidth)
        .frame(height: height)
        .animation(reduceMotion ? nil : Motion.snappy, value: clampedProgress ?? -1)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appActive = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            appActive = false
        }
        .accessibilityHidden(true)
    }

    private func drawSignalBars(in context: inout GraphicsContext, size: CGSize, phase: Double, progress: Double?) {
        let count = 28
        let padX: CGFloat = 16
        let usableW = max(1, size.width - padX * 2)
        let step = usableW / CGFloat(count - 1)
        let barW: CGFloat = max(2, min(3.2, step * 0.42))
        let midY = size.height * 0.50

        for idx in 0..<count {
            let norm = Double(idx) / Double(count - 1)
            let x = padX + CGFloat(idx) * step
            // Taper gently at the viewport edges.
            let edgeFade = sin(norm * .pi)
            let carrier = 0.5 + 0.5 * sin(norm * .pi * 4.0 - phase * 1.65)
            let amp = (0.14 + 0.28 * carrier) * (0.45 + 0.55 * edgeFade)
            let barH = max(5, size.height * amp)
            let rect = CGRect(x: x - barW * 0.5, y: midY - barH * 0.5, width: barW, height: barH)
            let barPath = Path(roundedRect: rect, cornerRadius: barW * 0.5)

            let color: Color
            if let progress {
                if norm <= progress {
                    color = (idx.isMultiple(of: 2) ? Palette.pool : tint).opacity(0.55)
                } else {
                    color = Palette.cream.opacity(0.11)
                }
            } else {
                let sweep = 0.5 + 0.5 * sin(norm * .pi * 2.0 - phase * 1.3)
                color = (idx.isMultiple(of: 3) ? Palette.mint : Palette.pool).opacity(0.16 + 0.30 * sweep)
            }
            context.fill(barPath, with: .color(color))
        }
    }

    private func drawHarmonicWaves(in context: inout GraphicsContext, size: CGSize, phase: Double, progress: Double?) {
        let layers: [(freq: Double, speed: Double, amp: CGFloat, phaseShift: Double, color: Color, width: CGFloat, fillAlpha: Double)] = [
            (2.2, 1.30, size.height * 0.20, 0.0, Palette.pool, 1.75, 0.14),
            (3.1, -0.95, size.height * 0.15, 1.4, tint, 1.25, 0.08),
            (4.3, 1.55, size.height * 0.10, 2.7, Palette.mint, 1.0, 0.05)
        ]

        let midY = size.height * 0.5
        let samples = 64

        for layer in layers {
            var strokePath = Path()
            var fillPath = Path()
            for step in 0...samples {
                let norm = Double(step) / Double(samples)
                let x = CGFloat(norm) * size.width
                let envelope = pow(sin(norm * .pi), 0.75)
                let progressGain: Double
                if let progress {
                    progressGain = norm <= progress ? 1.0 : 0.32
                } else {
                    progressGain = 1.0
                }
                let wave = sin(norm * .pi * 2.0 * layer.freq - phase * layer.speed + layer.phaseShift)
                let y = midY + CGFloat(wave * envelope * progressGain) * layer.amp
                if step == 0 {
                    strokePath.move(to: CGPoint(x: x, y: y))
                    fillPath.move(to: CGPoint(x: x, y: midY))
                    fillPath.addLine(to: CGPoint(x: x, y: y))
                } else {
                    strokePath.addLine(to: CGPoint(x: x, y: y))
                    fillPath.addLine(to: CGPoint(x: x, y: y))
                }
            }
            fillPath.addLine(to: CGPoint(x: size.width, y: midY))
            fillPath.closeSubpath()

            context.fill(fillPath, with: .color(layer.color.opacity(layer.fillAlpha)))
            context.stroke(strokePath, with: .color(layer.color.opacity(0.76)), lineWidth: layer.width)
        }

        if let progress, progress > 0.01, progress < 0.995 {
            let headX = CGFloat(progress) * size.width
            var head = Path()
            head.move(to: CGPoint(x: headX, y: size.height * 0.18))
            head.addLine(to: CGPoint(x: headX, y: size.height * 0.82))
            context.stroke(head, with: .color(Palette.cream.opacity(0.55)), lineWidth: 1)
        }
    }

    private func drawProgressBeam(in context: inout GraphicsContext, size: CGSize, progress: Double) {
        let insetX: CGFloat = 18
        let trackW = max(1, size.width - insetX * 2)
        let y = size.height - 9
        let trackRect = CGRect(x: insetX, y: y, width: trackW, height: 3)
        context.fill(Path(roundedRect: trackRect, cornerRadius: 1.5), with: .color(Palette.cream.opacity(0.14)))

        let fillW = max(3, trackW * CGFloat(progress))
        let fillRect = CGRect(x: insetX, y: y, width: fillW, height: 3)
        context.fill(
            Path(roundedRect: fillRect, cornerRadius: 1.5),
            with: .linearGradient(
                Gradient(colors: [Palette.pool, tint, Palette.mint]),
                startPoint: CGPoint(x: insetX, y: y),
                endPoint: CGPoint(x: insetX + fillW, y: y)
            )
        )
    }
}

/// Interactive segmented breakdown capsule bar for scan results (never fabricated values).
struct SegmentedResultBar: View {
    struct Segment: Identifiable {
        let id: String
        let title: String
        let bytes: Int64
        let tint: Color
    }

    let segments: [Segment]
    let totalBytes: Int64
    var selectedID: String? = nil
    var onSelect: ((String) -> Void)? = nil

    @State private var hoveredID: String?
    @Environment(\.reduceMotionEffective) private var reduceMotion

    private func legendRow(_ items: [Segment]) -> some View {
        HStack(spacing: Metrics.inner) {
            ForEach(items) { seg in legendItem(seg) }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func legendItem(_ seg: Segment) -> some View {
        let isFocused = selectedID == seg.id
        Button {
            onSelect?(seg.id)
        } label: {
            HStack(spacing: 5) {
                Circle().fill(seg.tint).frame(width: 7, height: 7)
                Text(seg.title).font(TypeScale.caption)
                    .foregroundStyle(isFocused ? Palette.cream : Palette.secondary)
                    .lineLimit(1)
                    .fixedSize()
                Text(Format.bytes(seg.bytes)).font(TypeScale.captionStrong).foregroundStyle(Palette.cream).monospacedDigit()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(isFocused ? seg.tint.opacity(0.18) : .clear)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isFocused ? seg.tint.opacity(0.45) : .clear, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isFocused ? [.isButton, .isSelected] : .isButton)
    }

    var body: some View {
        let nonZero = segments.filter { $0.bytes > 0 }
        if totalBytes > 0, !nonZero.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.compact) {
                GeometryReader { geo in
                    let availableWidth = geo.size.width - CGFloat(nonZero.count - 1) * 3
                    HStack(spacing: 3) {
                        ForEach(nonZero) { seg in
                            segmentCapsule(seg, availableWidth: availableWidth)
                        }
                    }
                    .animation(reduceMotion ? nil : Motion.snappy, value: hoveredID)
                    .animation(reduceMotion ? nil : Motion.snappy, value: selectedID)
                }
                .frame(height: 14)

                // Full names, never "Mail Attachme…": one row when it fits, otherwise two rows of two.
                ViewThatFits(in: .horizontal) {
                    legendRow(Array(nonZero.prefix(4)))
                    VStack(alignment: .leading, spacing: Metrics.tight) {
                        legendRow(Array(nonZero.prefix(2)))
                        legendRow(Array(nonZero.dropFirst(2).prefix(2)))
                    }
                }
            }
            .padding(Metrics.inner)
            .glassSurface(cornerRadius: Metrics.panelRadius, tint: Palette.backgroundInk.opacity(0.35), elevation: nil)
        }
    }

    private func segmentCapsule(_ segment: Segment, availableWidth: CGFloat) -> some View {
        let share = CGFloat(max(0.035, Double(segment.bytes) / Double(totalBytes)))
        let isHot = hoveredID == segment.id || selectedID == segment.id
        let isFocused = selectedID == segment.id
        let strokeColor: Color = isFocused ? Palette.cream.opacity(0.90) : Color.white.opacity(isHot ? 0.78 : 0.22)
        let strokeWidth: CGFloat = isFocused ? 1.5 : (isHot ? 1.2 : 0.6)
        let width = max(8, availableWidth * share)
        let scale: CGFloat = isHot && !reduceMotion ? 1.18 : 1.0
        let opacity = selectedID == nil || isFocused || hoveredID == segment.id ? 1.0 : 0.68
        let bytes = Format.bytes(segment.bytes)
        let traits: AccessibilityTraits = isFocused ? [.isButton, .isSelected] : .isButton

        return Capsule(style: .continuous)
            .fill(LinearGradient(
                colors: [segment.tint, segment.tint.opacity(0.75)],
                startPoint: .top,
                endPoint: .bottom
            ))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: strokeWidth)
            }
            .frame(width: width)
            .scaleEffect(y: scale)
            .opacity(opacity)
            .onHover { hoveredID = $0 ? segment.id : (hoveredID == segment.id ? nil : hoveredID) }
            .onTapGesture { onSelect?(segment.id) }
            .help("\(segment.title): \(bytes)")
            .accessibilityElement()
            .accessibilityLabel(Text("\(segment.title), \(bytes)"))
            .accessibilityAddTraits(traits)
    }
}
