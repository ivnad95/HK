import CoreGraphics
import Testing
@testable import HousekeepingCore

@Suite("Magnetic Dock Math")
struct DockMathTests {
    @Test func gaussianPeakAndSymmetry() {
        let peak = DockMath.magnification(distance: 0, sigma: 68, maxScale: 1.52)
        #expect(abs(peak - 1.52) < 0.0001)

        let left = DockMath.magnification(distance: -42, sigma: 68, maxScale: 1.52)
        let right = DockMath.magnification(distance: 42, sigma: 68, maxScale: 1.52)
        #expect(abs(left - right) < 0.0001)
        #expect(left > 1.0 && left < peak)
    }

    @Test func decaysMonotonicallyTowardRestingScale() {
        let near = DockMath.magnification(distance: 20)
        let mid = DockMath.magnification(distance: 70)
        let far = DockMath.magnification(distance: 260)
        #expect(near > mid)
        #expect(mid > far)
        #expect(far >= 1.0 && far < 1.01)
    }

    @Test func liftFollowsMagnificationProportionally() {
        #expect(DockMath.lift(scale: 1.0) == 0)
        #expect(abs(DockMath.lift(scale: 1.52, maxScale: 1.52, maxLift: 12) + 12) < 0.001)
        #expect(DockMath.lift(scale: 1.96, maxScale: 1.96, maxLift: 22) == -22)
    }

    @Test func restrainedDefaultsStayWithinPremiumLensBounds() {
        let peak = DockMath.magnification(distance: 0)
        #expect(peak >= 1.25 && peak <= 1.45)
        let lift = DockMath.lift(scale: peak)
        #expect(lift <= -6 && lift >= -12)
        let layout = DockMath.layout(count: 5, baseSize: 40, spacing: 10, pointerX: 100)
        #expect(layout.scales.allSatisfy { $0 >= 1 && $0 <= 1.45 })
    }

    @Test func layoutExpandsTotalWidthCleanlyWhenFocused() {
        let rest = DockMath.layout(count: 6, baseSize: 40, spacing: 8, pointerX: nil)
        #expect(rest.scales.allSatisfy { $0 == 1 })
        #expect(rest.totalWidth == CGFloat(6 * 40 + 5 * 8))

        let focused = DockMath.layout(count: 6, baseSize: 40, spacing: 8, pointerX: 120)
        #expect(focused.scales.contains { $0 > 1.25 })
        #expect(focused.scales.allSatisfy { $0 <= 1.45 })
        #expect(focused.totalWidth > rest.totalWidth)

        let wide = DockMath.layout(count: 6, baseSize: 40, spacing: 8, pointerX: 120, sigma: 68, maxScale: 1.52)
        #expect(wide.scales.contains { $0 > 1.4 })

        let strong = DockMath.layout(count: 6, baseSize: 48, spacing: 11, pointerX: 140, sigma: 92, maxScale: 1.96)
        #expect(strong.scales.contains { $0 > 1.9 })
    }
}
