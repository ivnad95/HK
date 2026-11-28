import HousekeepingCore
import SwiftUI

/// How one sphere is drawn this frame.
struct SphereLook: Equatable {
    enum Body: Equatable {
        /// Folders: clear Liquid Glass (macOS 26+), or the painted glass look before and while moving.
        case glass
        /// Files: frosted and matte, tinted by kind.
        case frosted
        /// "N small files" and "N smaller items": neutral, with a dashed rim.
        case group
    }

    var body: Body
    var hue: Color
    /// A lighter shade of `hue`: the caustic and the far side of the rim.
    var glow = Palette.cream
    var radius: CGFloat
    /// The radius at the camera target's depth: sizes the label, so it doesn't swell while the cloud turns.
    var nominal: CGFloat
    /// How far behind the nearest sphere: 0 there, 1 a whole cloud's width behind it.
    var depth: Double
    var isProtected = false
    var isSelected = false
    var isHovered = false
    /// Real `glassEffect`. Off on macOS 14–25, and while the map moves (see `SphereMapView`).
    var liquid = false
    var title = ""
    var detail = ""
    /// A nearer sphere covers where the label would go.
    var labelCovered = false

    /// Smallest sphere (screen radius) that carries its name and size inside; smaller ones show them on hover.
    static let innerLabelRadius: CGFloat = 22

    /// Big enough for the name and size inside (and not hidden behind a nearer sphere). Spheres the
    /// camera is flying into get too big for a label to mean anything.
    var showsInnerLabel: Bool {
        radius >= Self.innerLabelRadius && radius <= 420 && (!labelCovered || isHovered)
    }

    var labelFont: CGFloat { min(15, max(10, nominal * 0.2)) }
    /// Most of the sphere's width: long names in small spheres end in "…" (hover and the list show them whole).
    var labelWidth: CGFloat { max(nominal, Self.innerLabelRadius) * 1.8 }
}

/// Where the pointer is over the hovered sphere (−1…1 each way), so its highlight can lean towards
/// it. Only the hovered sphere reads it, so moving the pointer redraws that one sphere.
@MainActor @Observable
final class SphereGlint {
    var tilt = CGVector.zero
}

/// A still sphere: clear Liquid Glass underneath (macOS 26+), the painted light model on top, the
/// highlight in its own layer (it leans towards the pointer), then the lock or check badge and the
/// label. Moving spheres are drawn by `SphereCanvasLayer` instead.
///
/// Motion, all one-shot and off with Reduce Motion: a soft spring "breath" on hover, a highlight that
/// follows the pointer a little, and on selection a press-in pulse with a ripple, after which the
/// sphere stays a little lifted and larger (springing back when deselected).
struct SphereView: View, Equatable {
    let look: SphereLook
    /// The hovered sphere only.
    var glint: SphereGlint?
    @State private var pulses = 0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    nonisolated static func == (lhs: SphereView, rhs: SphereView) -> Bool {
        lhs.look == rhs.look && lhs.glint === rhs.glint
    }

    /// The hover breath: a soft spring that swells a little past its size and settles.
    static let breath = Motion.pop

    var body: some View {
        let r = look.radius
        let glassBody = look.liquid && look.body == .glass && GlassSupport.isLiquid
        let tilt = reduceMotion ? .zero : (glint?.tilt ?? .zero)
        // The paint, badge and label are the glass's own content: Liquid Glass draws its content on
        // top of itself (in a glass container, siblings would end up underneath it).
        SphereGlassBody(look: look, enabled: glassBody) {
            ZStack {
                Canvas { context, size in
                    SpherePainter.sphere(look, at: CGPoint(x: size.width / 2, y: size.height / 2), overGlass: glassBody,
                                         highlight: false, in: &context)
                }
                SphereHighlightLayer(look: look, tilt: tilt)
                    .animation(reduceMotion ? nil : .interactiveSpring(response: 0.38, dampingFraction: 0.86), value: tilt)
                if r >= 11 { SphereBadge(look: look) }
                if look.showsInnerLabel { SphereLabel(look: look).offset(y: r * 0.06) }
            }
            .frame(width: r * 2, height: r * 2)
        } underlay: {
            // Room below for the contact shadow and around for the selection glow.
            Canvas { context, size in
                SpherePainter.underlay(look, at: CGPoint(x: size.width / 2, y: size.height / 2), in: &context)
            }
            .frame(width: r * 2 + 40, height: r * 2.8 + 40)
            .allowsHitTesting(false)
        }
        .overlay { SelectionRipple(trigger: pulses) }
        .overlay {
            // A second, thin ring just outside the painted rim while selected: the static selected
            // state is stronger instead of anything glowing forever.
            if look.isSelected {
                Circle().stroke(Palette.amber.opacity(0.35), lineWidth: 1)
                    .padding(-max(3, min(6, r * 0.08)))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottom) {
            if look.isHovered && !look.showsInnerLabel { hoverLabel }
        }
        .blur(radius: blur)
        // The selection pulse: a quick press-in, a spring out past its size, and a settle.
        .keyframeAnimator(initialValue: 1.0, trigger: pulses) { content, scale in
            content.scaleEffect(scale)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(0.96, duration: 0.08 * SphereStage.timeScale)
                SpringKeyframe(1.08, duration: 0.18 * SphereStage.timeScale, spring: .snappy)
                SpringKeyframe(1.0, duration: 0.5 * SphereStage.timeScale, spring: .bouncy)
            }
        }
        // Hover breath and the held selected lift compose as the larger of the two, not the sum.
        .scaleEffect(heldScale)
        .offset(y: -heldLift)
        .animation(reduceMotion ? nil : Self.breath, value: look.isHovered)
        .animation(reduceMotion ? nil : Motion.snappy, value: look.isSelected)
        .onChange(of: look.isSelected) { _, selected in
            if selected && !reduceMotion { pulses += 1 }
        }
    }

    /// Hover swells to 1.06; a selected sphere is held a little larger, 1.04. Both: the larger wins.
    private var heldScale: CGFloat {
        guard !reduceMotion else { return 1 }
        return look.isHovered ? 1.06 : (look.isSelected ? 1.04 : 1)
    }

    /// Hover lifts up to 6 pt; a selected sphere stays lifted up to 8 pt. Both: the larger wins.
    private var heldLift: CGFloat {
        guard !reduceMotion else { return 0 }
        let r = look.radius
        return max(look.isHovered ? min(6, r * 0.12) : 0, look.isSelected ? min(8, r * 0.14) : 0)
    }

    /// Far spheres go slightly soft. Not real glass: a blur would cut it off from the backdrop it refracts.
    private var blur: CGFloat {
        guard !look.liquid, !look.isHovered, look.depth > 0.6 else { return 0 }
        return (look.depth - 0.6) * 2.2
    }

    /// Small spheres show their name and size under them while hovered.
    private var hoverLabel: some View {
        HStack(spacing: Metrics.inset) {
            Text(look.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
            Text(look.detail).foregroundStyle(Palette.secondary).monospacedDigit()
        }
        .font(TypeScale.caption)
        .padding(.horizontal, 9)
        .padding(.vertical, Metrics.tight)
        .background(Capsule().fill(Palette.backgroundTop.opacity(0.92)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        .fixedSize()
        .offset(y: 30)
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .offset(y: -4)))
    }
}

/// The sphere's highlight, redrawn as the tilt springs towards the pointer.
private struct SphereHighlightLayer: View, Animatable {
    let look: SphereLook
    var tilt: CGVector

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(tilt.dx, tilt.dy) }
        set { tilt = CGVector(dx: newValue.first, dy: newValue.second) }
    }

    var body: some View {
        Canvas { context, size in
            SphereLight.highlight(look, at: CGPoint(x: size.width / 2, y: size.height / 2), tilt: tilt, in: &context)
        }
        .allowsHitTesting(false)
    }
}

/// One amber ring that spreads out and fades when the sphere is selected. Invisible at rest.
private struct SelectionRipple: View {
    let trigger: Int

    private struct Ripple {
        var scale = 1.0
        var opacity = 0.0
    }

    var body: some View {
        Circle()
            .stroke(Palette.amber, lineWidth: 2)
            .keyframeAnimator(initialValue: Ripple(), trigger: trigger) { content, ripple in
                content.scaleEffect(ripple.scale).opacity(ripple.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    LinearKeyframe(1.0, duration: 0.02)
                    CubicKeyframe(1.42, duration: 0.75 * SphereStage.timeScale)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0.85, duration: 0.02)
                    CubicKeyframe(0, duration: 0.75 * SphereStage.timeScale)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Real glass under a folder sphere's content (macOS 26+), with the underlay behind the glass.
/// The painted sphere instead is rasterized once, underlay included: the spheres float on an
/// animated offset outside this view, and without a drawing group every frame of that redrew both
/// Canvases and the shadowed label of every sphere. Hover and selection still redraw the one sphere
/// they touch. Not on the glass path: a drawing group would flatten the glass.
private struct SphereGlassBody<Content: View, Underlay: View>: View {
    let look: SphereLook
    let enabled: Bool
    @ViewBuilder let content: () -> Content
    @ViewBuilder let underlay: () -> Underlay

    var body: some View {
        if enabled, #available(macOS 26.0, *) {
            content().glassEffect(SphereGlass.material(for: look), in: Circle()).background { underlay() }
        } else {
            content().background { underlay() }.drawingGroup()
        }
    }
}

/// Which Liquid Glass the folder spheres use. The clear variant refracts the backdrop like a glass
/// marble; the frosted `.regular` blurs it away and reads as grey plastic on this backdrop. The tint is
/// light, so the backdrop bends through; locked spheres take less of it.
@available(macOS 26.0, *)
enum SphereGlass {
#if HOUSEKEEPER_DEV
    /// `HK_SPHERE_GLASS=regular` (development builds) shows the frosted variant for comparison.
    static let frosted = ProcessInfo.processInfo.environment["HK_SPHERE_GLASS"] == "regular"
#else
    static let frosted = false
#endif

    static func material(for look: SphereLook) -> Glass {
        let tint = look.isProtected ? 0.18 : (look.isHovered ? 0.32 : 0.26)
        return (frosted ? Glass.regular : .clear).tint(look.hue.opacity(tint))
    }
}

/// Name and size across the middle of a sphere. Takes only what stays the same while the cloud
/// turns, so the moving map can reuse it as a canvas symbol.
struct SphereLabel: View {
    let title: String
    let detail: String
    let font: CGFloat
    let width: CGFloat

    init(look: SphereLook) {
        title = look.title
        detail = look.detail
        font = look.labelFont
        width = look.labelWidth
    }

    var body: some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.system(size: font, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8) // a long name shrinks a little before it ends in "…"
                .truncationMode(.tail)
            Text(detail)
                .font(.system(size: font - 2, weight: .regular))
                .foregroundStyle(Palette.cream.opacity(0.74))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(Palette.cream)
        .frame(maxWidth: width)
        // Clear glass shows the backdrop: a tight shadow keeps the text crisp, a soft one lifts it.
        .shadow(color: .black.opacity(0.6), radius: 1.5, y: 1)
        .shadow(color: .black.opacity(0.35), radius: 6)
        .allowsHitTesting(false)
    }
}

/// A lock for protected nodes, a check for selected ones, at the upper-right rim.
struct SphereBadge: View {
    let look: SphereLook

    static func size(_ r: CGFloat) -> CGFloat { max(14, min(22, r * 0.34)) }
    static func offset(_ r: CGFloat) -> CGSize { CGSize(width: r * 0.68, height: -r * 0.68) }

    var body: some View {
        let size = Self.size(look.radius)
        if look.isProtected {
            SphereBadge.lock(size).offset(Self.offset(look.radius))
        } else if look.isSelected {
            SphereBadge.check(size).offset(Self.offset(look.radius)).transition(.scale.combined(with: .opacity))
        }
    }

    static func lock(_ size: CGFloat) -> some View {
        Image(systemName: "lock.fill")
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(Palette.cream.opacity(0.85))
            .frame(width: size, height: size)
            .background(Circle().fill(Palette.backgroundTop.opacity(0.75)))
            .overlay(Circle().strokeBorder(Palette.cream.opacity(0.18), lineWidth: 0.5))
            .accessibilityHidden(true)
    }

    static func check(_ size: CGFloat) -> some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: size * 0.9, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(Palette.backgroundTop, Palette.amber)
            .shadow(color: Palette.amber.opacity(0.6), radius: 4)
            .accessibilityHidden(true)
    }
}

