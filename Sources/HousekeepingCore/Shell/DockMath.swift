import CoreGraphics
import Foundation

/// Pure mathematical interpolation for the Magnetic Liquid Glass Dock.
/// Computes smooth Gaussian magnification, progressive neighbor dispersion, and vertical emergence without idle timers.
public enum DockMath {
    /// Returns the Gaussian scale factor in `1.0...maxScale` for an item at horizontal distance `dx` from the pointer.
    public static func magnification(
        distance dx: CGFloat,
        sigma: CGFloat = 68,
        maxScale: CGFloat = 1.52
    ) -> CGFloat {
        guard sigma > 0, maxScale > 1 else { return 1 }
        let normalized = dx / sigma
        let weight = exp(-0.5 * normalized * normalized)
        return 1 + (maxScale - 1) * weight
    }

    /// Computes vertical lift (in points, negative moves up) proportional to the current magnification weight.
    public static func lift(scale: CGFloat, maxScale: CGFloat = 1.52, maxLift: CGFloat = 11) -> CGFloat {
        guard maxScale > 1 else { return 0 }
        let weight = max(0, min(1, (scale - 1) / (maxScale - 1)))
        return -maxLift * weight
    }

    /// Computes per-item horizontal scales and resting center X coordinates from a list of item centers and optional pointer X.
    public static func layout(
        count: Int,
        baseSize: CGFloat,
        spacing: CGFloat,
        pointerX: CGFloat?,
        sigma: CGFloat = 68,
        maxScale: CGFloat = 1.52
    ) -> (scales: [CGFloat], totalWidth: CGFloat) {
        guard count > 0 else { return ([], 0) }
        let step = baseSize + spacing
        guard let pointerX else {
            let scales = Array(repeating: CGFloat(1), count: count)
            return (scales, CGFloat(count) * baseSize + CGFloat(max(0, count - 1)) * spacing)
        }

        let scales: [CGFloat] = (0..<count).map { index in
            let center = CGFloat(index) * step + baseSize * 0.5
            return magnification(distance: pointerX - center, sigma: sigma, maxScale: maxScale)
        }
        let contentWidth = scales.reduce(0) { $0 + baseSize * $1 }
        let totalSpacing = CGFloat(max(0, count - 1)) * spacing
        return (scales, contentWidth + totalSpacing)
    }
}
