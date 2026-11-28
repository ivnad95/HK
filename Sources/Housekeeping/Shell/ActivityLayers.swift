import AppKit
import SwiftUI

/// Compositor-driven light effects. Draw an arc once with ImageRenderer and rotate the bitmap in Core Animation,
/// so a scan's SwiftUI views need no frame timer. Reduce Motion holds the same artwork still.
enum ActivityLayers {
    static let spinKey = "hk.spin"

    /// The comet-tail stops: smooth celestial fade with zero harsh white caps.
    static func tail(_ color: Color) -> [Color] {
        [
            color.opacity(0),
            color.opacity(0.02),
            color.opacity(0.08),
            color.opacity(0.25),
            color.opacity(0.60),
            color.opacity(0.95)
        ]
    }

    /// A comet-tail ring: SwiftUI's own `AngularGradient` stroke (the drawing M25 used), rendered once to a bitmap
    /// and set as a layer's contents, so what turns is exactly the ring the view drew. The layer's bounds are the
    /// ring's outer square; `radius` is to the stroke's centre line.
    /// A celestial energy ribbon ring: rendered once to a bitmap and set as a layer's contents.
    @MainActor static func comet(radius: CGFloat, lineWidth: CGFloat, color: Color, scale: CGFloat,
                                 highlight: Color? = nil) -> CALayer {
        let gradient: AngularGradient
        if let highlight {
            gradient = AngularGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .clear, location: 0.66),
                .init(color: color.opacity(0.18), location: 0.76),
                .init(color: color, location: 0.92),
                .init(color: highlight, location: 0.98),
                .init(color: .clear, location: 1),
            ], center: .center)
        } else {
            gradient = AngularGradient(colors: tail(color), center: .center)
        }
        let view = ZStack {
            // Atmospheric halo behind the energy ribbon
            Circle()
                .stroke(gradient,
                        style: StrokeStyle(lineWidth: lineWidth * 2.2, lineCap: .round))
                .opacity(0.38)
                .blur(radius: lineWidth * 0.8)
                .frame(width: 2 * radius, height: 2 * radius)
            // Primary silky energy ribbon
            Circle()
                .stroke(gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .frame(width: 2 * radius, height: 2 * radius)
        }
        .padding(lineWidth * 2.0)
        return bitmap(view, side: 2 * radius + lineWidth * 4, scale: scale)
    }

    @MainActor private static func bitmap(_ view: some View, side: CGFloat, scale: CGFloat) -> CALayer {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        layer.contents = renderer.cgImage
        layer.contentsScale = scale
        return layer
    }

    /// A stroked circle (track, drifting ring, ping) centred in its bounds.
    static func ring(radius: CGFloat, lineWidth: CGFloat, color: NSColor, scale: CGFloat) -> CAShapeLayer {
        let side = 2 * radius + lineWidth
        let layer = CAShapeLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        layer.path = CGPath(ellipseIn: layer.bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2), transform: nil)
        layer.fillColor = nil
        layer.strokeColor = color.cgColor
        layer.lineWidth = lineWidth
        layer.contentsScale = scale
        return layer
    }

    /// A dashed/segmented reticle ring (calibrated instrument scale).
    static func reticle(radius: CGFloat, lineWidth: CGFloat, color: NSColor, dashes: [NSNumber], scale: CGFloat) -> CAShapeLayer {
        let side = 2 * radius + lineWidth
        let layer = CAShapeLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        layer.path = CGPath(ellipseIn: layer.bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2), transform: nil)
        layer.fillColor = nil
        layer.strokeColor = color.cgColor
        layer.lineWidth = lineWidth
        layer.lineDashPattern = dashes
        layer.contentsScale = scale
        return layer
    }

    /// Turns `layer` clockwise (or counter-clockwise) once per `period`, forever, or holds it at `rest` when not animated.
    /// Angles are SwiftUI's (clockwise positive, 0° at three o'clock); the layers live in AppKit's unflipped geometry,
    /// where a positive `rotation.z` is counter-clockwise, hence the sign.
    static func spin(_ layer: CALayer, period: Double, animated: Bool, rest: Angle = .zero, clockwise: Bool = true) {
        layer.removeAnimation(forKey: spinKey)
        layer.setValue(-rest.radians, forKeyPath: "transform.rotation.z")
        guard animated else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = -rest.radians
        let delta = clockwise ? -2 * Double.pi : 2 * Double.pi
        turn.toValue = -rest.radians + delta
        turn.duration = period
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        layer.add(turn, forKey: spinKey)
    }

}

/// A layer-hosting view (AppKit's unflipped geometry) with no hit testing; subclasses centre their layers in
/// `place()`, so no coordinate ever depends on the flip.
class ActivityLayerView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        let root = CALayer()
        root.masksToBounds = false
        layer = root
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var backingScale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
    var centre: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }

    override func layout() {
        super.layout()
        place()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = backingScale
        func visit(_ layer: CALayer) {
            layer.contentsScale = scale
            layer.mask?.contentsScale = scale
            layer.sublayers?.forEach(visit)
        }
        layer.map(visit)
    }

    /// Centres every sublayer; called on layout. Subclasses that need more override it.
    func place() {
        let centre = centre
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.sublayers?.forEach { $0.position = centre }
        CATransaction.commit()
    }
}

/// `CometRing`'s host: one comet on the view's edge, turning once per `period`; held at 0° when not animated.
struct CometRingHost: NSViewRepresentable {
    let color: Color
    let lineWidth: CGFloat
    let period: Double
    let animated: Bool

    struct Config: Equatable {
        var color: Color
        var lineWidth: CGFloat
        var period: Double
        var animated: Bool
    }

    final class Host: ActivityLayerView {
        var config: Config? { didSet { if config != oldValue { rebuild() } } }
        private var comet: CALayer?
        private var builtRadius: CGFloat = 0

        override func layout() {
            super.layout()
            if radius != builtRadius { rebuild() }
        }

        /// The stroke is centred on the view's edge, as `Circle().stroke` draws it; the root layer doesn't clip.
        private var radius: CGFloat { min(bounds.width, bounds.height) / 2 }

        private func rebuild() {
            comet?.removeFromSuperlayer()
            comet = nil
            builtRadius = radius
            guard let config, radius > 0 else { return }
            let comet = ActivityLayers.comet(radius: radius, lineWidth: config.lineWidth, color: config.color, scale: backingScale)
            comet.position = centre
            layer?.addSublayer(comet)
            ActivityLayers.spin(comet, period: config.period, animated: config.animated)
            self.comet = comet
        }
    }

    func makeNSView(context: Context) -> Host { Host(frame: .zero) }

    func updateNSView(_ host: Host, context: Context) {
        host.config = Config(color: color, lineWidth: lineWidth, period: period, animated: animated)
    }
}
