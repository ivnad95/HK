import SwiftUI

/// A loading placeholder shaped like a `ListRow`, with a gentle shimmer while it's on screen
/// (it only exists while something loads). Static under Reduce Motion.
struct SkeletonRow: View {
    var iconSize: CGFloat = 26
    /// Varies the bar widths so a stack of placeholders doesn't look like a grid.
    var seed = 0
    var minHeight: CGFloat = Metrics.rowHeight
    @State private var phase: CGFloat = -0.5
    @Environment(\.reduceMotionEffective) private var reduceMotion

    private static let widths: [CGFloat] = [0.62, 0.48, 0.70, 0.55]

    var body: some View {
        shapes
            .foregroundStyle(Palette.cream.opacity(0.09))
            .overlay {
                if !reduceMotion {
                    GeometryReader { geometry in
                        LinearGradient(
                            colors: [.clear, Palette.cream.opacity(0.07), Palette.pool.opacity(0.20), .white.opacity(0.24), Palette.cream.opacity(0.07), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(width: geometry.size.width * 0.45)
                        .offset(x: phase * geometry.size.width)
                    }
                    .mask { shapes }
                    .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, Metrics.control)
            .frame(minHeight: minHeight)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(Motion.shimmer.delay(Double(seed % 4) * 0.08)) {
                    phase = 1.1
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Loading")
    }

    private var shapes: some View {
        HStack(spacing: Metrics.control) {
            RoundedRectangle(cornerRadius: iconSize * 0.29, style: .continuous)
                .frame(width: iconSize, height: iconSize)
            GeometryReader { geometry in
                VStack(alignment: .leading, spacing: Metrics.inset) {
                    Capsule().frame(width: geometry.size.width * Self.widths[seed % 4], height: 9)
                    Capsule().frame(width: geometry.size.width * Self.widths[(seed + 2) % 4] * 0.6, height: 7)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 22)
            Capsule().frame(width: 52, height: 9)
        }
    }
}
