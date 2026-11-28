import Foundation
@testable import HousekeepingCore

/// A throwaway directory tree under the temp folder. Every test that touches the file system
/// works inside one of these; nothing in tests points at real user paths.
final class Fixture {
    let root: URL
    let roots: Roots
    private var lockedPaths: [String] = []
    private var flaggedPaths: [String] = []

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("hk-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        root = URL(fileURLWithPath: PathUtils.realPath(base.path)!, isDirectory: true)
        roots = Roots(fixture: root)
    }

    var home: URL { roots.home }

    /// Creates a file with `bytes` of data at a root-relative or `~/`-relative path.
    @discardableResult
    func file(_ path: String, bytes: Int = 100, contents: Data? = nil) throws -> URL {
        let url = resolve(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (contents ?? Data(repeating: 0x61, count: bytes)).write(to: url)
        return url
    }

    @discardableResult
    func dir(_ path: String) throws -> URL {
        let url = resolve(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func symlink(_ path: String, to destination: String) throws -> URL {
        let url = resolve(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: destination)
        return url
    }

    func plist(_ path: String, _ object: Any) throws -> URL {
        let data = try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
        return try file(path, contents: data)
    }

    /// chmod 000; restored in `remove()`.
    func lock(_ url: URL) {
        chmod(url.path, 0)
        lockedPaths.append(url.path)
    }

    /// chflags (e.g. UF_IMMUTABLE, "locked" in Finder); cleared in `remove()`.
    func flag(_ url: URL, _ flags: Int32) throws {
        guard chflags(url.path, UInt32(flags)) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM) }
        flaggedPaths.append(url.path)
    }

    /// `~/x` → fixture home, `/x` → fixture root.
    func resolve(_ path: String) -> URL {
        if path == "~" { return roots.home }
        if path.hasPrefix("~/") { return roots.home(String(path.dropFirst(2))) }
        return roots.path(path.hasPrefix("/") ? path : "/" + path)
    }

    /// Test teardown: removes only this fixture's own temp folder.
    func remove() {
        for path in flaggedPaths { chflags(path, 0) }
        for path in lockedPaths { chmod(path, 0o755) }
        let temp = PathUtils.realPath(FileManager.default.temporaryDirectory.path) ?? ""
        precondition(root.path.hasPrefix(temp) && root.lastPathComponent.hasPrefix("hk-fixture-"))
        try? FileManager.default.removeItem(at: root)
    }
}
