import AppKit
import SwiftUI

/// The brand mark next to the name: the sidebar header and the menu-bar popover. The app icon's house and broom,
/// cropped from the bundle's `AppIcon.icns` (its lettering in the lower quarter is unreadable at 30 pt, M22 P3-13),
/// as a disc on a soft glass plate, with the inner rim `IconTile` has, so it belongs to the glass language (M26 D10).
/// Without an app bundle (`swift run`) there's no icon file, so an SF Symbol stands in. The menu-bar item itself
/// stays a template symbol (MenuBarScene).
struct BrandMark: View {
    /// The visible plate's side, in points.
    var side: CGFloat = 30

    /// The house-and-broom region of the artwork, as fractions of its side from the top-left: a square that stops
    /// just above the lettering. Re-pick it if the icon changes.
    nonisolated private static let region = CGRect(x: 0.215, y: 0.10, width: 0.61, height: 0.61)

    /// Cropped once from the bundle's `AppIcon.icns`. The drawing handler re-runs per context, so the disc is drawn
    /// from the largest representation at the display's scale.
    private static let mark: NSImage? = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }
        .map(crop)

    nonisolated private static func crop(_ icon: NSImage) -> NSImage {
        let size = icon.size
        // NSImage draws from a bottom-left origin; the region is given from the top.
        let source = CGRect(x: region.minX * size.width, y: (1 - region.maxY) * size.height,
                            width: region.width * size.width, height: region.height * size.height)
        return NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            icon.draw(in: rect, from: source, operation: .sourceOver, fraction: 1)
            return true
        }
    }

    var body: some View {
        let inset = side * 0.1
        let disc = side - 2 * inset
        Group {
            if let mark = Self.mark {
                Image(nsImage: mark)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: disc, height: disc)
                    .clipShape(Circle())
                    .overlay { IconTile.rim(Circle(), accent: .white, size: side) }
            } else {
                IconTile(symbol: "house.and.flag", accent: Palette.freeAction, size: disc)
            }
        }
        .frame(width: side, height: side)
        .glassCircle()
        .accessibilityHidden(true)
    }
}
