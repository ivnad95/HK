import AppKit
import SwiftUI

/// Housekeeper's material system: Liquid Glass on macOS 26 and later, a frosted-material fallback on macOS 14–25.
/// Rules: glass for containers (sidebar, cards, panels, bars, buttons), quiet fills for rows inside them.
/// Never stack glass on glass. Every container takes the same gloss (`GlassGloss`) on top, so the whole window is
/// lit from one direction instead of looking like a stack of frosted stickers.
enum GlassSupport {
#if HOUSEKEEPER_DEV
    /// Development builds: `HK_GLASS_FALLBACK=1` forces the macOS 14–25 look (to check it on a newer Mac).
    static let forceFallback = ProcessInfo.processInfo.environment["HK_GLASS_FALLBACK"] == "1"
    static let forceOpaque = ProcessInfo.processInfo.environment["HK_REDUCE_TRANSPARENCY"] == "1"
    static let forceHighContrast = ProcessInfo.processInfo.environment["HK_INCREASE_CONTRAST"] == "1"
#else
    static let forceOpaque = false
    static let forceHighContrast = false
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

    /// A glass capsule (buttons, chips that float, search fields).
    func glassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: Capsule(), tint: tint, interactive: interactive, elevation: nil))
    }

    /// A sculpted optical capsule with physical edge thickness and floating elevation.
    func sculptedCapsule(tint: Color? = nil, interactive: Bool = false, elevation: Elevation? = .rest) -> some View {
        modifier(GlassSurface(shape: Capsule(style: .continuous), tint: tint, interactive: interactive, elevation: elevation))
    }

    /// An asymmetric or organic-radius optical panel with prominent refractive rim.
    func opticalPanel(cornerRadius: CGFloat = Metrics.cardRadius, tint: Color? = nil,
                      elevation: Elevation? = .raised) -> some View {
        modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                              tint: tint, interactive: false, elevation: elevation))
    }

    /// A glass circle (badges, the Scan button).
    func glassCircle(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: Circle(), tint: tint, interactive: interactive, elevation: nil))
    }

    /// A confirm sheet's chrome: block padding, one of two widths, the teal backdrop, cream text.
    func sheetChrome(_ width: SheetWidth = .regular) -> some View {
        padding(Metrics.block)
            .frame(width: width.points)
            .background {
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .fill(Palette.sheet)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Palette.cream.opacity(0.28), Palette.pool.opacity(0.10)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .allowsHitTesting(false)
            }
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
        let isOpaque = opaque || GlassSupport.forceOpaque
        let isHighContrast = contrast == .increased || GlassSupport.forceHighContrast
        if isOpaque || isHighContrast {
            content.background {
                shape.fill(Palette.backgroundBottom)
                if let tint { shape.fill(tint) }
            }
            .overlay(shape.strokeBorder(isHighContrast ? Palette.cream.opacity(0.65) : Palette.stroke,
                                        lineWidth: isHighContrast ? 1.5 : 1).allowsHitTesting(false))
        } else if GlassSupport.isLiquid, #available(macOS 26.0, *) {
            // Real Liquid Glass underneath (true refraction on 26); the gloss adds the thickness the material
            // can't show on a dark backdrop, plus the grain that dithers our gradients.
            content
                .background(shape.fill(Palette.backgroundInk.opacity(elevation == nil ? 0 : 0.76)))
                .glassEffect(glass, in: shape)
                .overlay {
                    if isHighContrast {
                        shape.strokeBorder(Palette.cream.opacity(0.72), lineWidth: 1.5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .glassGloss(shape, tint: tint, intensity: 0.55, glow: elevation != nil)
                .elevated(elevation ?? .rest, visible: elevation != nil)
        } else {
            content
                .background {
                    ZStack {
                        // Clean translucent dark-teal glass instead of muddy grey .ultraThinMaterial
                        shape.fill(Palette.backgroundInk.opacity(0.64))
                        if let tint { shape.fill(tint.opacity(0.85)) }
                    }
                }
                .glassGloss(shape, tint: tint, intensity: 0.55, glow: elevation != nil)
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

/// Premium Liquid Glass helpers (M26 premium pass)

/// A container that enables glass morphing between its children on macOS 26+.
/// Falls back to a simple HStack on older macOS.
struct GlassMorphContainer<Content: View>: View {
    var spacing: CGFloat = 20
    let namespace: Namespace.ID
    @ViewBuilder let content: () -> Content

    var body: some View {
        if GlassSupport.isLiquid, #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}

/// Shared-element glass morph for selection (tab bar, sidebar, dock).
/// On macOS 26+: uses glassEffectUnion with the provided namespace.
/// On older macOS: uses matchedGeometryEffect as fallback.
struct GlassMorphSelection: ViewModifier {
    let isSelected: Bool
    let id: String
    let namespace: Namespace.ID
    let accent: Color

    func body(content: Content) -> some View {
        if isSelected, GlassSupport.isLiquid, #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.tint(accent.opacity(0.22)), in: Capsule(style: .continuous))
                .glassEffectID(id, in: namespace)
        } else {
            content
        }
    }
}

extension View {
    /// Applies glass morph selection styling (liquid glass on 26+, matched geometry before).
    func glassMorphSelected(_ isSelected: Bool, id: String, in namespace: Namespace.ID, accent: Color) -> some View {
        modifier(GlassMorphSelection(isSelected: isSelected, id: id, namespace: namespace, accent: accent))
    }
}

/// The window's light. See `AuroraBackdrop`; kept under this name because every screen already asks for it.
struct GlassBackdrop: View {
    let accent: Color
    var atmosphere: WorkspaceAtmosphere? = nil

    var body: some View {
        AuroraBackdrop(accent: accent, atmosphere: atmosphere)
    }
}

/// One press and hover grammar (M26 D3): a `Palette.hover` wash under the pointer with a 1.015 lift, 0.97 while
/// pressed, on `Motion.snappy`. With Reduce Motion the wash still appears and a press dims instead of moving.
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
        if pressed { return 0.975 }
        return hot && lift ? 1.012 : 1
    }
}

/// One soft beat on a destructive confirm and on Put Back success in the main window (M26 D3).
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
/// `glassEffectID`; before 26 the caller's matched-geometry fill glides instead.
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

/// Primary action: the one teal control. Dark ink on teal passes AA at this size; cream on teal does not, which
/// is why the label stays dark. Disabled, it drops the accent and matches a disabled secondary button, so the
/// accent fill only ever marks something you can press.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let accent = Palette.freeAction
        configuration.label
            .font(TypeScale.bodyStrong)
            .padding(.horizontal, Metrics.header)
            .padding(.vertical, 10)
            .foregroundStyle(isEnabled ? Palette.onAccent : Palette.cream.opacity(0.4))
            .background {
                Capsule().fill(isEnabled
                               ? LinearGradient(colors: [Palette.pool, accent], startPoint: .top, endPoint: .bottom)
                               : LinearGradient(colors: [Palette.panelStrong, Palette.panelStrong], startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                Capsule().strokeBorder(LinearGradient(colors: [
                    Palette.cream.opacity(hovering && isEnabled ? 0.72 : 0.28),
                    Palette.cream.opacity(0.08)
                ], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .elevated(.rest, visible: isEnabled)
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
            .overlay {
                Capsule().strokeBorder(Palette.cream.opacity(isEnabled ? 0.16 : 0.06), lineWidth: 0.8)
                    .allowsHitTesting(false)
            }
            .pressable(pressed: configuration.isPressed)
    }
}

/// A quiet caption link ("Scan Again", "Open Trash"): `ink` at rest, cream under the pointer, padded to a 24 pt target.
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

/// Confirms before replacing a scan whose results and selections would otherwise be lost.
struct ReplaceScanButton: View {
    let title: String
    let symbol: String
    let needsConfirmation: Bool
    let action: () -> Void
    @State private var confirming = false

    var body: some View {
        Button {
            if needsConfirmation { confirming = true } else { action() }
        } label: {
            Label(title, systemImage: symbol)
        }
        .alert("Discard current scan?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) { }
            Button(title, role: .destructive, action: action)
        } message: {
            Text("The current results and selections will be discarded. No files will be moved.")
        }
    }
}

