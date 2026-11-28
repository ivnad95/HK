import AppKit
import SwiftUI

/// Housekeeper's material system: Liquid Glass on macOS 26 and later, a frosted-material
/// fallback on macOS 14–25. Rules: glass for containers (sidebar, cards, panels, bars, buttons),
/// quiet fills for rows inside them. Never stack glass on glass.
enum GlassSupport {
#if HOUSEKEEPER_DEV
    /// Development builds: `HK_GLASS_FALLBACK=1` forces the macOS 14–25 look (to check it on a newer Mac).
    static let forceFallback = ProcessInfo.processInfo.environment["HK_GLASS_FALLBACK"] == "1"
#endif

    static var isLiquid: Bool {
#if HOUSEKEEPER_DEV
        if forceFallback { return false }
#endif
        if #available(macOS 26.0, *) { return true }
        return false
    }
}

extension View {
    /// A glass container with continuous corners, `raised` by default (M26 D1: the depth comes from `Elevation`).
    func glassSurface(cornerRadius: CGFloat = Metrics.glassRadius, tint: Color? = nil, interactive: Bool = false,
                      elevation: Elevation? = .raised) -> some View {
        modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                              tint: tint, interactive: interactive, elevation: elevation))
    }

    /// A glass capsule (buttons, chips that float, search fields). No shadow: lighter and cheaper (M26 D1).
    func glassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: Capsule(), tint: tint, interactive: interactive, elevation: nil))
    }

    /// A glass circle (badges, the Scan button).
    func glassCircle(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: Circle(), tint: tint, interactive: interactive, elevation: nil))
    }

    /// A confirm sheet's chrome: block padding, one of two widths, the teal backdrop, cream text (M26 D1: the seven
    /// sheets shared this inline).
    func sheetChrome(_ width: SheetWidth = .regular) -> some View {
        padding(Metrics.block)
            .frame(width: width.points)
            .background(Palette.sheet)
            .foregroundStyle(Palette.cream)
    }
}

/// `Metrics.sheetWidth` or `Metrics.sheetWidthWide`, by name at the call site.
enum SheetWidth {
    case regular, wide
    var points: CGFloat { self == .regular ? Metrics.sheetWidth : Metrics.sheetWidthWide }
}

struct GlassSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    let tint: Color?
    let interactive: Bool
    /// `nil`: no shadow (capsules, circles, chips inside a card).
    let elevation: Elevation?

    func body(content: Content) -> some View {
        if opaque {
            content.background {
                shape.fill(Palette.backgroundBottom)
                if let tint { shape.fill(tint) }
            }
                .overlay(shape.strokeBorder(Palette.stroke, lineWidth: 1).allowsHitTesting(false))
        } else if GlassSupport.isLiquid, #available(macOS 26.0, *) {
            content.glassEffect(glass, in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(Palette.stroke, lineWidth: 1.25)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            let rim = (elevation ?? .rest).rimOpacity
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill((Palette.backgroundBottom).opacity(0.48))
                        // Callers pass the tint strength they want (same as Liquid Glass's `.tint`).
                        if let tint { shape.fill(tint) }
                        shape.fill(LinearGradient(colors: [.white.opacity(0.10), .clear],
                                                  startPoint: .top, endPoint: .center))
                    }
                }
                .overlay {
                    // Specular rim: bright at the top edge, fading downwards with crisp bevel.
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(min(1, rim * 1.15)), .white.opacity(rim * 0.35), .white.opacity(0.03)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .elevated(elevation ?? .rest, visible: elevation != nil)
        }
    }

    @available(macOS 26.0, *)
    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

/// Groups nearby glass shapes so they blend and morph together (macOS 26+); a plain stack before.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        if GlassSupport.isLiquid, #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}

/// The glass refracts soft pools of light over the Free and Pro window palettes.
struct GlassBackdrop: View {
    let accent: Color
    /// Shifts the light pools per module, so switching modules feels like moving through a space.
    var seed: Int = 0
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                LinearGradient(colors: [accent.opacity(0.38), Palette.backgroundBottom, Palette.backgroundInk],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                glow(Palette.pool, opacity: 0.35, radius: size.width * 0.64)
                    .position(x: size.width * 0.16, y: 0)
                glow(accent, opacity: 0.24,
                     radius: size.width * 0.48)
                    .position(x: size.width * (0.72 + 0.03 * CGFloat(seed % 4)), y: size.height * 0.88)
            }
            .animation(reduceMotion ? nil : Motion.module, value: seed)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func glow(_ color: Color, opacity: Double, radius: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color.opacity(opacity), color.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: radius))
            .frame(width: radius * 2, height: radius * 2)
    }
}

/// One press and hover grammar (M26 D3): a `Palette.hover` wash under the pointer with a 1.015 lift, 0.97 while
/// pressed, on `Motion.snappy`. With Reduce Motion the wash still appears and a press dims instead of moving.
/// Rows and text links pass `lift: false`; button styles pass `configuration.isPressed`.
struct Pressable<S: Shape>: ViewModifier {
    let pressed: Bool
    let shape: S
    let lift: Bool
    /// For a caller that also changes its ink under the pointer (a text link, a dismiss cross).
    let onHover: ((Bool) -> Void)?
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func body(content: Content) -> some View {
        let hot = hovering && isEnabled
        content
            .overlay(shape.fill(Palette.hover).opacity(hot ? 1 : 0).allowsHitTesting(false))
            .scaleEffect(scale(hot: hot))
            .opacity(pressed && reduceMotion ? 0.8 : 1)
            .contentShape(shape)
            .animation(reduceMotion ? nil : Motion.snappy, value: pressed)
            .animation(reduceMotion ? nil : Motion.snappy, value: hot)
            .onHover { inside in
                hovering = inside
                onHover?(inside && isEnabled)
            }
    }

    private func scale(hot: Bool) -> CGFloat {
        if reduceMotion { return 1 }
        if pressed { return 0.97 }
        return hot && lift ? 1.015 : 1
    }
}

/// One soft beat on a destructive confirm and on Put Back success in the main window (M26 D3; the menu bar had
/// its own). `.alignment` is the quietest pattern; nothing on Reduce Motion's side: it's touch, not motion.
enum Haptic {
    @MainActor static func beat() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    @MainActor static func tick() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
    @MainActor static func generic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }
}

extension View {
    /// See `Pressable`. `shape` is the wash and the hit area (a capsule by default).
    func pressable<S: Shape>(pressed: Bool = false, in shape: S = Capsule(), lift: Bool = true,
                             onHover: ((Bool) -> Void)? = nil) -> some View {
        modifier(Pressable(pressed: pressed, shape: shape, lift: lift, onHover: onHover))
    }
}

/// On macOS 26 a selected tab is tinted glass applied to the label itself (inside a `GlassEffectContainer` a glass
/// *background* is composited above its siblings and covers the text) and morphs to the next tab through
/// `glassEffectID`; before 26 the caller's matched-geometry fill glides instead (M26 D6).
struct TabGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let selected: Bool
    let accent: Color
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if selected && opaque {
            content.background(accent.opacity(0.22), in: Capsule())
        } else if selected, GlassSupport.isLiquid, #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.tint(accent.opacity(0.22)), in: Capsule(style: .continuous))
                .glassEffectID(id, in: namespace)
        } else {
            content
        }
    }
}

extension View {
    /// See `TabGlass`.
    func tabGlass(selected: Bool, accent: Color, id: String, in namespace: Namespace.ID) -> some View {
        modifier(TabGlass(selected: selected, accent: accent, id: id, namespace: namespace))
    }
}

/// Primary action: amber-tinted glass capsule.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let accent = Palette.freeAction
        configuration.label
            .font(TypeScale.bodyStrong)
            .padding(.horizontal, Metrics.header)
            .padding(.vertical, 9)
            .foregroundStyle(Palette.cream.opacity(isEnabled ? 0.9 : 0.45))
            .glassCapsule(tint: accent.opacity(isEnabled ? 0.96 : 0.18), interactive: isEnabled)
            .elevated(.raised, tint: accent, visible: hovering) // M24: a glow under the pointer
            .pressable(pressed: configuration.isPressed, onHover: { hovering = $0 })
    }
}

/// Secondary action: clear glass capsule. `compact`: a smaller one for a choice inside a settings row (M24).
struct SecondaryButtonStyle: ButtonStyle {
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? TypeScale.body : TypeScale.bodyEmphasis)
            .padding(.horizontal, compact ? Metrics.inner : 15)
            .padding(.vertical, compact ? Metrics.inset : Metrics.compact)
            .foregroundStyle(Palette.cream.opacity(isEnabled ? 1 : 0.4))
            .glassCapsule(interactive: isEnabled)
            .pressable(pressed: configuration.isPressed)
    }
}

/// A quiet caption link ("Scan Again", "Open Trash"): `ink` at rest, cream under the pointer, padded to a 24 pt target
/// (M22 HT-4). Callers set the font.
struct LinkButtonStyle: ButtonStyle {
    var ink: Color = Palette.secondary
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(hovering ? Palette.cream : ink)
            .padding(.vertical, 5)
            .padding(.horizontal, Metrics.tight)
            .pressable(pressed: configuration.isPressed, lift: false, onHover: { hovering = $0 })
    }
}

