import AppKit
import SwiftUI

/// M23: a still sphere that floats like a marble resting on water, without a SwiftUI commit per frame.
///
/// The sphere's SwiftUI view is hosted in its own layer-backed `NSHostingView`, and Core Animation moves that
/// layer up and down in the render server: no view update, no layout, no re-rasterisation while it floats.
/// Every SwiftUI way of doing this (an animated offset per sphere, one timeline moving all of them) cost 20–40 %
/// of a core, because each tick is a full commit of this window. Pointer events pass through (`hitTest` is nil):
/// the clear hit layer in `SphereCloudLayer` takes clicks, the menu, help and VoiceOver.
struct FloatingSphere: NSViewRepresentable {
    let look: SphereLook
    let glint: SphereGlint?
    let seed: Int32
    let reduceMotion: Bool

    /// Up to 3 pt by size.
    var amplitude: CGFloat { min(3, max(1, look.radius * 0.04)) }

    func makeNSView(context: Context) -> Host {
        let host = Host(rootView: AnyView(content))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.masksToBounds = false // the contact shadow and selection glow reach past the frame
        host.shown = Shown(look: look, glint: glint, reduceMotion: reduceMotion)
        host.applyFloat(seed: seed, amplitude: reduceMotion ? 0 : amplitude)
        return host
    }

    /// M26 P17: every sphere's host is updated whenever the map's frame is rebuilt (a hover change, a
    /// selection); only a sphere whose look or glint changed gets a new root view.
    func updateNSView(_ host: Host, context: Context) {
        let shown = Shown(look: look, glint: glint, reduceMotion: reduceMotion)
        if host.shown != shown {
            host.rootView = AnyView(content)
            host.shown = shown
        }
        host.applyFloat(seed: seed, amplitude: reduceMotion ? 0 : amplitude)
    }

    /// What the host's root view was last built from.
    struct Shown: Equatable {
        let look: SphereLook
        let glint: SphereGlint?
        let reduceMotion: Bool

        static func == (lhs: Shown, rhs: Shown) -> Bool {
            lhs.look == rhs.look && lhs.glint === rhs.glint && lhs.reduceMotion == rhs.reduceMotion
        }
    }

    /// The hosted view carries the environment it needs itself: nothing crosses an `NSHostingView` boundary.
    private var content: some View {
        SphereView(look: look, glint: glint)
            .environment(\.reduceMotionEffective, reduceMotion)
    }

    final class Host: NSHostingView<AnyView> {
        private var floating: (seed: Int32, amplitude: CGFloat)?
        var shown: Shown?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// One `CABasicAnimation` on the layer's vertical translation: eased, autoreversing, forever, phased by
        /// the sphere's id so neighbours are out of step. Re-applied only when the amplitude changes.
        func applyFloat(seed: Int32, amplitude: CGFloat) {
            guard floating?.seed != seed || floating?.amplitude != amplitude else { return }
            floating = (seed, amplitude)
            layer?.removeAnimation(forKey: Self.key)
            guard amplitude > 0, let layer else { return }
            let phase = Double((UInt32(bitPattern: seed) &* 2_654_435_761) % 1000) / 1000
            let halfPeriod = 3.2 + phase * 1.8
            let bob = CABasicAnimation(keyPath: "transform.translation.y")
            bob.fromValue = amplitude
            bob.toValue = -amplitude
            bob.duration = halfPeriod
            bob.autoreverses = true
            bob.repeatCount = .infinity
            bob.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bob.beginTime = CACurrentMediaTime() - phase * halfPeriod * 2
            bob.isRemovedOnCompletion = false
            layer.add(bob, forKey: Self.key)
        }

        private static let key = "hk.float"
    }
}
