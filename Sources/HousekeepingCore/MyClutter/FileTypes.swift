import Foundation
import UniformTypeIdentifiers

/// File kind and package detection by name extension, using the system's type database.
/// Results are cached per extension; safe to call from many threads.
enum FileTypes {
    private static let cache = TypeCache()

    /// Kind facet for a file, or for a package directory when `isDirectory` is true.
    static func kind(ofName name: String, isDirectory: Bool = false) -> FileKind {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return .other }
        return cache.kind(ext, isDirectory: isDirectory) {
            let type = isDirectory ? UTType(filenameExtension: ext, conformingTo: .directory)
                                   : UTType(filenameExtension: ext)
            if let type, type.conforms(to: .archive) || type.conforms(to: .diskImage) { return .archives }
            if let type, type.conforms(to: .image) { return .images }
            if let type, type.conforms(to: .movie) || type.conforms(to: .video) { return .videos }
            if let type, [.pdf, .text, .rtf, .compositeContent, .presentation, .spreadsheet].contains(where: type.conforms) {
                return .documents
            }
            if extraArchives.contains(ext) { return .archives }
            if extraVideos.contains(ext) { return .videos }
            return .other
        }
    }

    /// True for a directory that macOS treats as a single document or bundle
    /// (`.app`, `.photoslibrary`, `.framework`, `.pages`, `.sparsebundle`, …).
    static func isPackage(directoryName name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        return cache.isPackage(ext) {
            if extraPackages.contains(ext) { return true }
            guard let type = UTType(filenameExtension: ext, conformingTo: .directory) else { return false }
            return type.conforms(to: .package) || type.conforms(to: .bundle)
        }
    }

    static func isImage(_ name: String) -> Bool { kind(ofName: name) == .images }

    private static let extraArchives: Set<String> = ["rar", "tgz", "tbz", "zst", "lz4", "cab", "sit", "sitx"]
    private static let extraVideos: Set<String> = ["mkv", "webm", "flv", "wmv", "mts", "m2ts", "vob"]
    /// Packages the type database may not know about when the owning app isn't installed.
    private static let extraPackages: Set<String> = ["app", "photoslibrary", "photolibrary", "bundle", "framework",
                                                     "fcpbundle", "logicx", "musiclibrary", "imovielibrary",
                                                     "aplibrary", "migratedphotolibrary"]
}

private final class TypeCache: @unchecked Sendable {
    private let lock = NSLock()
    private var kinds: [String: FileKind] = [:]
    private var packages: [String: Bool] = [:]

    func kind(_ ext: String, isDirectory: Bool, compute: () -> FileKind) -> FileKind {
        let key = isDirectory ? "/" + ext : ext
        if let cached = lock.withLock({ kinds[key] }) { return cached }
        let value = compute()
        lock.withLock { kinds[key] = value }
        return value
    }

    func isPackage(_ ext: String, compute: () -> Bool) -> Bool {
        if let cached = lock.withLock({ packages[ext] }) { return cached }
        let value = compute()
        lock.withLock { packages[ext] = value }
        return value
    }
}

/// Per-thread I/O policy for reading file contents during a scan: never download iCloud
/// placeholders and never bump access times (so scanning doesn't make files look recently used).
enum ReadOnlyIO {
    static func prepareThread() {
        disableDatalessMaterialization()
        _ = setiopolicy_np(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_SCOPE_THREAD, IOPOL_ATIME_UPDATES_OFF)
    }
}
