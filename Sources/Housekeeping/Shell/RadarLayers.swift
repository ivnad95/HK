import AppKit
import SwiftUI

/// One cached reflection. Changing a scan count never rebuilds or restarts its layer.
struct RadarHost: NSViewRepresentable {
    let tint: Color
    let highlight: Color
    let radius: CGFloat
    let animated: Bool

    struct Configuration: Equatable {
        let tint: Color
        let highlight: Color
        let radius: CGFloat
        let animated: Bool
    }

    final class Host: ActivityLayerView {
        var configuration: Configuration? {
            didSet { if configuration != oldValue { rebuild() } }
        }

        private var arc: CALayer?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(syncMotion),
                    name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            syncMotion()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            rebuild()
        }

        private func rebuild() {
            layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            arc = nil
            guard let config = configuration, config.radius > 0 else { return }
            let track = ActivityLayers.ring(radius: config.radius, lineWidth: 1,
                                            color: NSColor(config.tint.opacity(0.25)), scale: backingScale)
            let reflection = ActivityLayers.comet(radius: config.radius, lineWidth: 2.4, color: config.tint,
                                                  scale: backingScale, highlight: config.highlight)
            arc = reflection
            layer?.addSublayer(track)
            layer?.addSublayer(reflection)
            place()
            syncMotion()
        }

        @objc private func syncMotion() {
            guard let arc, let configuration else { return }
            let moving = configuration.animated && window?.occlusionState.contains(.visible) == true
            if moving && arc.animation(forKey: ActivityLayers.spinKey) != nil { return }
            ActivityLayers.spin(arc, period: 3, animated: moving, rest: .degrees(-60))
        }
    }

    func makeNSView(context: Context) -> Host { Host(frame: .zero) }

    func updateNSView(_ host: Host, context: Context) {
        host.configuration = Configuration(tint: tint, highlight: highlight, radius: radius, animated: animated)
    }
}
