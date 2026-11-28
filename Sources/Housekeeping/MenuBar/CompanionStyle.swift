import HousekeepingCore
import SwiftUI

/// The menu-bar window's own look (M13). Everything here is drawn by us and opaque, so the window reads the same on a
/// light or dark Mac, over any desktop, whether or not the system honours the dark pin:
/// - an opaque deep-teal backdrop fills the window;
/// - cards are dark tinted fills (teal-black with a few % cream), never system glass that samples what's behind;
/// - text uses three fixed inks with their contrast measured on the card fill (scripts/contrast.swift, docs/log/M13.md).

/// Card identities (amber stays for actions).
enum CompanionTint {
    // Every colour comes from `Palette` or a module accent (M22 P2-19, M23): one change reaches the window and the panel.
    static let disk = ModuleStyle.of(.spaceLens).accent
    static let critical = Palette.critical
    static let drives = ModuleStyle.of(.applications).accent
    static let memory = Palette.mint
    static let wired = ModuleStyle.of(.myClutter).accent
    static let compressed = ModuleStyle.of(.applications).accent
    static let download = Palette.download
    static let upload = Palette.upload
    static let trash = Palette.trash
    // M20 Live tab
    static let cpu = Palette.cpu
    static let gpu = Palette.gpu
    static let heat = Palette.amber
    static let battery = Palette.battery
    static let efficiency = Palette.mint

    /// Cool → warm → hot for temperatures in °C.
    static func temperature(_ celsius: Double) -> Color {
        celsius >= 90 ? critical : celsius >= 75 ? heat : celsius >= 55 ? wired : memory
    }

    static func pressure(_ level: MemoryPressure) -> Color {
        switch level {
        case .unknown: CompanionInk.muted
        case .normal: Palette.mint
        case .warning: Palette.warning
        case .critical: critical
        }
    }
}

/// Text inks on a card, the main window's three (M22 P2-19). Measured on the card fill: primary ≈ 13:1,
/// secondary ≈ 8:1, muted ≈ 6:1 (≥ 4.5:1 for small text).
enum CompanionInk {
    static let primary = Palette.cream
    static let secondary = Palette.secondary
    static let muted = Palette.tertiary
    /// Dark text on amber and mint fills.
    static let onAccent = Palette.onAccent
}

/// The window's backdrop: an opaque deep-teal gradient with a few soft light pools. Static (nothing moves while idle).
struct CompanionBackdrop: View {

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                // M26 D1: the window's teals, no local hex.
                LinearGradient(colors: [Palette.backgroundTop, Palette.backgroundDeep, Palette.backgroundInk],
                               startPoint: .top, endPoint: .bottom)
                pool(Palette.pool, opacity: 0.34, radius: size.width * 0.62)
                    .position(x: size.width * 0.86, y: size.height * 0.04)
                pool(CompanionTint.disk, opacity: 0.10, radius: size.width * 0.55)
                    .position(x: size.width * 0.10, y: min(size.height * 0.16, 190))
                pool(Palette.mint, opacity: 0.07, radius: size.width * 0.6)
                    .position(x: size.width * 0.05, y: size.height * 0.70)
                pool(Palette.amber, opacity: 0.08, radius: size.width * 0.5)
                    .position(x: size.width * 0.92, y: size.height * 1.0)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func pool(_ color: Color, opacity: Double, radius: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color.opacity(opacity), color.opacity(0)], center: .center,
                                 startRadius: 0, endRadius: radius))
            .frame(width: radius * 2, height: radius * 2)
    }
}

/// A card's body: teal-black with a few % cream, a top sheen and a 1 px lit top rim, at `Elevation.rest`
/// (M26 D1: the depth ramp and the palette the window uses; the inner shadow went, it read as pressed).
struct CompanionSurface: ViewModifier {
    var cornerRadius: CGFloat = Metrics.glassRadius
    /// The hero card: a touch lighter, with a glow of `glow` in its top-left corner.
    var glow: Color?
    /// Lights the rim (hover).
    var lit = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(Palette.backgroundInk)
                    shape.fill(Palette.cream.opacity(glow == nil ? 0.045 : 0.06))
                    if let glow {
                        shape.fill(RadialGradient(colors: [glow.opacity(0.16), glow.opacity(0)], center: .topLeading,
                                                  startRadius: 0, endRadius: 260))
                    }
                    shape.fill(LinearGradient(colors: [.white.opacity(0.045), .clear], startPoint: .top, endPoint: .center))
                }
            }
            .overlay {
                let rim = (lit ? Elevation.raised : .rest).rimOpacity
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(rim), .white.opacity(0.05),
                                                           .white.opacity(lit ? 0.08 : 0.025)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .elevated(.rest)
    }
}

extension View {
    func companionSurface(cornerRadius: CGFloat = Metrics.glassRadius, glow: Color? = nil, lit: Bool = false) -> some View {
        modifier(CompanionSurface(cornerRadius: cornerRadius, glow: glow, lit: lit))
    }
}

/// A hairline between sections of a card.
struct CompanionDivider: View {
    var body: some View {
        Rectangle().fill(Palette.hairline).frame(height: 1).accessibilityHidden(true)
    }
}

/// M25: a row's own symbol pulsing while its work runs. A symbol effect, not a spinner loop, because this window
/// stays open for minutes; mounted only while the work runs. Still under Reduce Motion: the plain text beside it
/// carries the state, so the symbol is hidden from accessibility.
struct CompanionWorkingSymbol: View {
    let symbol: String
    var tint: Color = Palette.amber
    var size: CGFloat = 30
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        Image(systemName: symbol)
            .font(TypeScale.subtitle.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .symbolEffect(.pulse, isActive: !reduceMotion)
            .symbolEffectsRemoved(reduceMotion)
            .accessibilityHidden(true)
    }
}

