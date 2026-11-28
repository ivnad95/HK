import AppKit
import SwiftUI

extension AppModel {
    var windowWorkActive: Bool {
        switch companion?.cleaner.phase {
        case .scanning, .cleaning, .undoing: return true
        default: break
        }
        let uninstall = applications?.uninstaller
        return activity != nil || flows.values.contains(where: { $0.undoing })
            || spaceLens?.undoing == true
            || uninstall?.step == .preparing || uninstall?.step == .quitting || uninstall?.step == .moving || uninstall?.undoing == true
            || applications?.updates.isChecking == true || historyScreen?.workingEntry != nil
            || performance?.runningTask != nil || performance?.busyItem != nil
            || performance?.undoing == true || protection?.isWorking == true
    }
}

struct WindowWorkEdge: NSViewRepresentable {
    let active: Bool
    let reduced: Bool
    let softened: Bool

    func makeNSView(context: Context) -> EdgeView { EdgeView() }

    func updateNSView(_ view: EdgeView, context: Context) {
        view.configure(active: active, reduced: reduced, softened: softened)
    }

    final class EdgeView: NSView {
        private let rim = CAShapeLayer()
        private let highlight = CAGradientLayer()
        private let rimMask = CAShapeLayer()
        private let beam = CALayer()
        private let rainbow = CAGradientLayer()
        private let trailMask = CALayer()
        private let segments = (0..<7).map { _ in CAShapeLayer() }
        private var active = false
        private var reduced = false
        private var eligible = false
        private var softened = false
        private var pending: Task<Void, Never>?
        private var started: CFTimeInterval?
        private var perimeter: CGFloat = 0

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for shape in [rim, rimMask] + segments {
                shape.fillColor = nil
                shape.lineCap = .round
                shape.lineWidth = 1.5
            }
            rim.strokeColor = NSColor.darkGray.withAlphaComponent(0.55).cgColor
            rimMask.strokeColor = NSColor.white.cgColor
            highlight.mask = rimMask
            highlight.colors = [NSColor.white.withAlphaComponent(0.34).cgColor, NSColor.clear.cgColor]
            highlight.startPoint = CGPoint(x: 0, y: 1)
            highlight.endPoint = CGPoint(x: 0.55, y: 0.5)
            rainbow.type = .conic
            rainbow.startPoint = CGPoint(x: 0.5, y: 0.5)
            rainbow.endPoint = CGPoint(x: 0.5, y: 1)
            let rainbowHex: [UInt32] = [0xFF8CBC, 0xFFD495, 0xFDF6AD, 0x81F5C4, 0x78DBFF, 0x9998FF, 0xDC92FF, 0xFF8CBC]
            rainbow.colors = rainbowHex.map { rgb in
                let red = CGFloat((rgb >> 16) & 0xFF) / 255
                let green = CGFloat((rgb >> 8) & 0xFF) / 255
                let blue = CGFloat(rgb & 0xFF) / 255
                return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1).cgColor
            }
            rainbow.mask = trailMask
            beam.addSublayer(rainbow)
            for (index, segment) in segments.enumerated() {
                segment.lineWidth = 3.6 + CGFloat(index) * 0.7
                segment.strokeColor = NSColor.white.withAlphaComponent(index == 0 ? 0.94 : 0.21 - CGFloat(index) * 0.025).cgColor
                trailMask.addSublayer(segment)
            }
            beam.shadowColor = NSColor(srgbRed: 0.78, green: 0.64, blue: 1, alpha: 1).cgColor
            beam.shadowRadius = 12
            beam.shadowOpacity = 1
            beam.shadowOffset = .zero
            beam.opacity = 0
            for item in [rim, highlight, beam] { layer?.addSublayer(item) }
        }

        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                    name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            refresh()
        }

        private var visible: Bool { window?.occlusionState.contains(.visible) == true }

        func configure(active: Bool, reduced: Bool, softened: Bool) {
            let intensityChanged = softened != self.softened
            self.softened = softened
            let motionChanged = reduced != self.reduced
            self.active = active
            self.reduced = reduced
            refresh()
            if eligible, started != nil {
                if motionChanged { renderBeam() }
                if intensityChanged { setBrightness(softened ? 0.44 : 1) }
            }
        }

        @objc private func refresh() {
            let next = visible && active
            guard eligible != next else { return }
            eligible = next
            pending?.cancel()
            if next {
                pending = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                    guard let self, eligible else { return }
                    started = CACurrentMediaTime()
                    renderBeam()
                    setBrightness(softened ? 0.44 : 1)
                }
            } else {
                started = nil
                setBrightness(0)
                for segment in segments {
                    let phase = segment.presentation()?.lineDashPhase ?? segment.lineDashPhase
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    segment.lineDashPhase = phase
                    segment.removeAllAnimations()
                    CATransaction.commit()
                }
            }
        }

        private func setBrightness(_ value: Float) {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.24)
            CATransaction.setDisableActions(reduced || !visible)
            beam.opacity = value
            CATransaction.commit()
        }

        override func layout() {
            super.layout()
            let rect = bounds.insetBy(dx: 4, dy: 4)
            guard rect.width > 24, rect.height > 24 else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            // Explicit clockwise path in unflipped AppKit coordinates, starting on the top edge.
            let path = CGMutablePath()
            let radius: CGFloat = 12
            path.move(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
            let corners = [CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY),
                           CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY)]
            for i in corners.indices {
                path.addArc(tangent1End: corners[i], tangent2End: corners[(i + 1) % 4], radius: radius)
            }
            path.closeSubpath()
            highlight.frame = bounds
            beam.frame = bounds
            rainbow.frame = bounds
            trailMask.frame = bounds
            for shape in [rim, rimMask] + segments { shape.frame = bounds; shape.path = path }
            perimeter = 2 * (rect.width + rect.height) - 8 * radius + 2 * .pi * radius
            if started != nil { renderBeam() }
        }

        private func renderBeam() {
            guard let started, perimeter > 0 else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            for (index, segment) in segments.enumerated() {
                let length = perimeter * (0.052 + CGFloat(index) * 0.025)
                // Align the heads so the wider, softer bands trail the bright core.
                let phase = length
                segment.lineDashPattern = [NSNumber(value: Double(length)), NSNumber(value: Double(perimeter - length))]
                segment.lineDashPhase = phase
                segment.removeAnimation(forKey: "orbit")
                guard !reduced else { continue }
                let orbit = CABasicAnimation(keyPath: "lineDashPhase")
                orbit.fromValue = phase
                orbit.toValue = phase - perimeter
                orbit.timingFunction = CAMediaTimingFunction(name: .linear)
                orbit.duration = 2.65
                orbit.beginTime = segment.convertTime(started, from: nil)
                orbit.repeatCount = .infinity
                segment.add(orbit, forKey: "orbit")
            }
        }
    }
}
