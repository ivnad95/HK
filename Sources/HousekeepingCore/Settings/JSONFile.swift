import Darwin
import Foundation
import os

/// Logger subsystems (app.housekeeping, .core, .helper) keep the internal name, like the bundle ID, so log
/// filters and saved Console queries still match after the product became Housekeeper.
let coreLog = Logger(subsystem: "app.housekeeping.core", category: "core")

/// Load/save a Codable value as a JSON file. A corrupt file is moved aside (never deleted)
/// and reported to the caller instead of being silently replaced.
enum JSONFile {
    struct LoadResult<T> {
        var value: T?
        var error: String?
        var unreadableOriginal = false
    }

    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> LoadResult<T> {
        let statErr = PathUtils.lstatError(url.path)
        if statErr == ENOENT || statErr == ENOTDIR { return LoadResult(value: nil, error: nil) }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            let message = "Couldn't read \(url.lastPathComponent): \(error.localizedDescription)"
            coreLog.error("\(message, privacy: .public)")
            return LoadResult(value: nil, error: message, unreadableOriginal: true)
        }
        do {
            return LoadResult(value: try decoder.decode(T.self, from: data), error: nil)
        } catch {
            let aside = url.deletingPathExtension()
                .appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970)).json")
            let moved = (try? FileManager.default.moveItem(at: url, to: aside)) != nil
            let message = "Couldn't read \(url.lastPathComponent): \(error.localizedDescription)"
                + (moved ? " (kept as \(aside.lastPathComponent))" : "")
            coreLog.error("\(message, privacy: .public)")
            return LoadResult(value: nil, error: message, unreadableOriginal: !moved)
        }
    }

    /// Creates the parent directory and verifies we can create and remove a tiny probe file there, without rewriting the target.
    static func preflightWrite(to url: URL) -> String? {
        let directory = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let probe = directory.appendingPathComponent(".\(url.lastPathComponent).probe-\(UUID().uuidString)")
            try Data().write(to: probe, options: .withoutOverwriting)
            try FileManager.default.removeItem(at: probe)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
