#if HOUSEKEEPER_DEV // Development builds only.
import AppKit
import SwiftUI

/// `HK_AUTOPILOT=render:spheres HK_RENDER_OUT=/tmp/x.png`: renders a row of sample spheres (the painted
/// path, as the moving map and macOS 14–25 draw them) to a PNG and quits, so the sphere look can be
/// checked without a window or screen-recording rights.
@MainActor
enum SphereRenderProbe {
    static func write(to path: String) {
        func look(_ body: SphereLook.Body, _ hue: Color, _ r: CGFloat, _ title: String, _ detail: String,
                  locked: Bool = false, selected: Bool = false, hovered: Bool = false) -> SphereLook {
            var l = SphereLook(body: body, hue: hue, radius: r, nominal: r, depth: 0)
            l.glow = SphereHues.glow(hue)
            l.isProtected = locked; l.isSelected = selected; l.isHovered = hovered
            l.title = title; l.detail = detail
            return l
        }
        let view = ZStack {
            LinearGradient(colors: [Palette.backgroundTop, Palette.backgroundBottom], startPoint: .top, endPoint: .bottom)
            HStack(spacing: 44) {
                SphereView(look: look(.glass, Color(hex: 0x5FC3D6), 120, "Users", "291.16 GB", locked: true))
                SphereView(look: look(.glass, Color(hex: 0x7AA7E0), 70, "opt", "17.93 GB"))
                SphereView(look: look(.glass, Color(hex: 0xE6C35C), 55, ".ollama", "104.9 MB", selected: true))
                SphereView(look: look(.glass, Color(hex: 0x6CC4A1), 48, "Library", "9.53 GB", hovered: true))
                SphereView(look: look(.frosted, Color(hex: 0xF2A541), 40, "big.mov", "4 GB"))
                SphereView(look: look(.group, Palette.cream, 22, "12 smaller", ""))
            }
            .padding(60)
        }
        .frame(width: 960, height: 420)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
#endif
