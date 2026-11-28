import AppKit
import HousekeepingCore
import SwiftUI

/// One folder's sphere map: the children picked for it, packed in 3D (see `SphereLayout`), with
/// what each sphere stands for. Built once per folder and viewport shape (`SpaceLensModel.cloud`).
struct SphereCloud {
    struct Key: Hashable {
        let folder: Int32
        let aspect: Double
    }

    /// What a sphere says on its label.
    struct Caption: Equatable {
        let title: String
        let detail: String
    }

    let folder: Int32
    /// Largest first; the first one sits at the centre.
    let spheres: [SphereLayout.Sphere]
    /// One per sphere, in `spheres` order (M26 P16: formatted once here, not per sphere per frame).
    let captions: [Caption]
    let nodes: [Int32: SpaceNode]
    /// The "N smaller items" sphere, if there is one.
    let groupedCount: Int
    let groupedSize: Int64
    /// Changes when the spheres are packed differently (another folder, viewport shape or set of items).
    let signature: Int

    init(folder: Int32, children: [SpaceNode], aspect: Double) {
        self.folder = folder
        let picked = SphereLayout.pick(children.map { SphereLayout.Item(id: $0.id, size: $0.size) })
        spheres = SphereLayout.layout(picked.items, aspect: aspect)
        let nodes = Dictionary(uniqueKeysWithValues: children.map { ($0.id, $0) })
        self.nodes = nodes
        groupedCount = picked.groupedCount
        groupedSize = picked.groupedSize
        captions = spheres.map { sphere in
            if let node = nodes[sphere.id] { return Caption(title: node.displayName, detail: Format.bytes(node.size)) }
            return Caption(title: "\(picked.groupedCount.formatted()) smaller items", detail: Format.bytes(picked.groupedSize))
        }
        var hasher = Hasher()
        hasher.combine(folder)
        for sphere in spheres {
            hasher.combine(sphere.id)
            hasher.combine(sphere.center)
            hasher.combine(sphere.radius)
        }
        signature = hasher.finalize()
    }

    /// Viewport shapes are rounded to tenths, so small resizes don't re-pack the cloud.
    static func bucket(_ aspect: Double) -> Double { (min(max(aspect, 0.5), 3) * 10).rounded() / 10 }

    func sphere(_ id: Int32) -> SphereLayout.Sphere? { spheres.first { $0.id == id } }

    /// The sphere standing for `id`, or the "smaller items" sphere if `id` was grouped.
    func sphereOrGroup(_ id: Int32) -> SphereLayout.Sphere? {
        sphere(id) ?? (nodes[id] != nil ? sphere(SphereLayout.groupID) : nil)
    }
}

/// Sphere colours: folders in the module's cool hues (by rank), files by kind, groups neutral.
enum SphereHues {
    static func hue(for node: SpaceNode?, rank: Int) -> Color {
        guard let node else { return Palette.cream }
        if node.status != .complete { return Palette.warning }
        switch node.kind {
        case .directory: return LensColors.folderHues[rank % LensColors.folderHues.count]
        case .smallerFiles: return Palette.cream
        case .file: return FileKind(name: node.name).hue
        }
    }

    @MainActor private static var glows: [Color: Color] = [:]

    /// A lighter shade of `hue` (half-way to white): the light a glass sphere gathers and its far rim.
    @MainActor static func glow(_ hue: Color) -> Color {
        if let cached = glows[hue] { return cached }
        let light = NSColor(hue).usingColorSpace(.sRGB)?.blended(withFraction: 0.5, of: .white).map { Color(nsColor: $0) } ?? hue
        glows[hue] = light
        return light
    }
}

/// A file's kind, from its extension, for the sphere tint.
enum FileKind {
    case video, audio, image, archive, document, other

    init(name: String) {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "mov", "mp4", "m4v", "mkv", "avi", "webm", "hevc", "mts": self = .video
        case "wav", "mp3", "m4a", "aac", "flac", "aif", "aiff", "caf", "ogg", "logicx": self = .audio
        case "jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "raw", "dng", "cr2", "nef", "arw", "psd", "webp":
            self = .image
        case "zip", "dmg", "pkg", "tar", "gz", "tgz", "xz", "bz2", "7z", "rar", "iso", "xip", "pack", "img", "sparseimage":
            self = .archive
        case "pdf", "txt", "md", "rtf", "doc", "docx", "pages", "key", "numbers", "xls", "xlsx", "ppt", "pptx", "csv",
             "json", "js", "ts", "swift", "py", "html", "css", "db", "sqlite", "log":
            self = .document
        default: self = .other
        }
    }

    var hue: Color {
        switch self {
        case .video: Color(hex: 0xE58FB2)
        case .audio: Color(hex: 0xB59BF0)
        case .image: Color(hex: 0x9ACF7E)
        case .archive: Color(hex: 0xF2A541)
        case .document: Color(hex: 0xE8D3A0)
        case .other: Color(hex: 0xC9BFAE)
        }
    }

    var label: String {
        switch self {
        case .video: "video"
        case .audio: "audio"
        case .image: "image"
        case .archive: "archive"
        case .document: "document"
        case .other: "file"
        }
    }
}
