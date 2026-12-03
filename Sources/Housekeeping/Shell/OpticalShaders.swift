import SwiftUI

extension View {
    /// Applies static optical Fresnel refraction and caustic dispersion along surface edges when transparency is active.
    @ViewBuilder
    func opticalFresnelOverlay(tint: Color, intensity: Double = 1.0, active: Bool = true) -> some View {
        if active {
            overlay {
                GeometryReader { proxy in
                    let w = proxy.size.width
                    let h = proxy.size.height
                    ZStack {
                        // Upper-left warm champagne key-light edge refraction
                        LinearGradient(
                            colors: [
                                Palette.champagne.opacity(0.07 * intensity),
                                .clear,
                                tint.opacity(0.16 * intensity)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .blendMode(.plusLighter)

                        // Subtle chromatic caustic along lower-right rim
                        RadialGradient(
                            colors: [tint.opacity(0.22 * intensity), Palette.pool.opacity(0.08 * intensity), .clear],
                            center: .bottomTrailing,
                            startRadius: 0,
                            endRadius: max(w, h) * 0.65
                        )
                        .blendMode(.plusLighter)
                    }
                    .allowsHitTesting(false)
                }
            }
        } else {
            self
        }
    }
}
