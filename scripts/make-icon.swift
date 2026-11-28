// Fallback app icon, used by scripts/bundle.sh only when the user's artwork (Resources/AppIconSource.png, turned
// into the icon by scripts/make-icon-from-artwork.swift) is missing: a layered glass tile (deep teal, lit from the
// top), a cream house with soft depth and a glowing amber sparkle. Usage: swift scripts/make-icon.swift <out.iconset>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func symbol(_ name: String, pointSize: CGFloat, colors: [NSColor]) -> NSImage? {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: colors))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
}

func render(_ size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    let cg = context.cgContext

    let inset = s * 0.1
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = tile.width * 0.225
    let path = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)

    // Drop shadow under the tile.
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    color(0x0E2A2B).setFill()
    path.fill()
    cg.restoreGState()

    // Body: deep teal, lit from the top, with a mint light pool and an amber glow near the corner.
    path.addClip()
    NSGradient(colors: [color(0x1C5256), color(0x12373A), color(0x0B2224)])!.draw(in: path, angle: -90)
    NSGradient(colors: [color(0x7FD1B9, 0.38), color(0x7FD1B9, 0)])!
        .draw(fromCenter: NSPoint(x: tile.minX + tile.width * 0.3, y: tile.maxY - tile.height * 0.15), radius: 0,
              toCenter: NSPoint(x: tile.minX + tile.width * 0.3, y: tile.maxY - tile.height * 0.15), radius: tile.width * 0.75,
              options: [])
    NSGradient(colors: [color(0xF2A541, 0.30), color(0xF2A541, 0)])!
        .draw(fromCenter: NSPoint(x: tile.maxX - tile.width * 0.2, y: tile.maxY - tile.height * 0.22), radius: 0,
              toCenter: NSPoint(x: tile.maxX - tile.width * 0.2, y: tile.maxY - tile.height * 0.22), radius: tile.width * 0.38,
              options: [])

    // House with a soft shadow for depth.
    if let house = symbol("house.fill", pointSize: tile.width * 0.42, colors: [color(0xF4EFE6)]) {
        let r = NSRect(x: tile.midX - house.size.width / 2, y: tile.midY - house.size.height / 2 - tile.height * 0.04,
                       width: house.size.width, height: house.size.height)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        house.draw(in: r)
        cg.restoreGState()
    }
    // Sparkle with an amber glow.
    if let spark = symbol("sparkle", pointSize: tile.width * 0.2, colors: [color(0xF6B95C)]) {
        let r = NSRect(x: tile.maxX - tile.width * 0.335, y: tile.maxY - tile.height * 0.345,
                       width: spark.size.width, height: spark.size.height)
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: s * 0.05, color: color(0xF2A541, 0.9).cgColor)
        spark.draw(in: r)
        cg.restoreGState()
    }

    // Glass: specular sheen across the top half and a lit rim.
    let sheen = NSBezierPath(roundedRect: NSRect(x: tile.minX, y: tile.midY + tile.height * 0.02, width: tile.width,
                                                 height: tile.height * 0.48), xRadius: radius, yRadius: radius)
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.20), NSColor.white.withAlphaComponent(0.0)])!.draw(in: sheen, angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let rim = NSBezierPath(roundedRect: tile.insetBy(dx: s * 0.003, dy: s * 0.003), xRadius: radius, yRadius: radius)
    rim.lineWidth = max(1, s * 0.006)
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.55), NSColor.white.withAlphaComponent(0.06)])!
        .draw(in: rim.strokedPath(width: rim.lineWidth), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

extension NSBezierPath {
    func strokedPath(width: CGFloat) -> NSBezierPath {
        let cgPath = self.cgPath.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return NSBezierPath(cgPath: cgPath)
    }
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: output.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: output.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
