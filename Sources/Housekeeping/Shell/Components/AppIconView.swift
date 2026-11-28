import AppKit
import SwiftUI

/// M26 P21: an app icon loaded off the main thread (the Launch Services lookup and `NSWorkspace.icon(forFile:)`
/// both read the bundle), cached per pixel size, and faded in behind a neutral tile — the `ClutterThumbnail`
/// pattern, shared by the Uninstaller rows (by path), the review columns and list rows (by bundle ID).
struct AsyncAppIcon: View {
    enum Source: Hashable {
        case path(String)
        case bundleID(String)
    }

    let source: Source
    let size: CGFloat
    /// Shown until the icon is ready, and instead of it for an app that isn't installed.
    let fallback: String
    var fallbackTint: Color = IconTile.neutral
    @State private var image: NSImage?
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().frame(width: size, height: size).transition(.opacity)
            } else {
                IconTile(symbol: fallback, accent: fallbackTint, size: size)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: source) {
            let pixels = Int(size * 2)
            let key = AppIconCache.key(source, pixels: pixels)
            if let cached = AppIconCache.shared.object(forKey: key) {
                image = cached // no fade on a cache hit: rows re-render often
                return
            }
            if AppIconCache.missing.contains(key) { return }
            let source = source
            let loaded = await Task.detached(priority: .utility) { () -> CGImage? in
                AppIconCache.render(source, pixels: pixels)
            }.value
            guard !Task.isCancelled else { return }
            guard let loaded else {
                AppIconCache.missing.insert(key)
                return
            }
            let nsImage = NSImage(cgImage: loaded, size: NSSize(width: size, height: size))
            AppIconCache.shared.setObject(nsImage, forKey: key)
            Motion.perform(reduceMotion, Motion.snappy) { image = nsImage }
        }
    }
}

@MainActor
enum AppIconCache {
    static let shared: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 800
        return cache
    }()
    /// Bundle IDs with no app installed (and paths with no icon), so they aren't looked up again.
    static var missing: Set<NSString> = []

    static func key(_ source: AsyncAppIcon.Source, pixels: Int) -> NSString {
        switch source {
        case .path(let path): "\(pixels)|path|\(path)" as NSString
        case .bundleID(let id): "\(pixels)|id|\(id)" as NSString
        }
    }

    /// Off the main thread: the icon's best representation for `pixels`, or nil when there's no such app.
    nonisolated static func render(_ source: AsyncAppIcon.Source, pixels: Int) -> CGImage? {
        let path: String? = switch source {
        case .path(let path): path
        case .bundleID(let id): id.isEmpty ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path
        }
        guard let path else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: path)
        var rect = NSRect(origin: .zero, size: NSSize(width: pixels, height: pixels))
        return icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
