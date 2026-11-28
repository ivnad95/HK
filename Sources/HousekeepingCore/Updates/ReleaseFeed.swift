import Foundation

/// The newest Housekeeper release, as announced by the update feed. Link-out only: Housekeeper shows
/// it and opens `downloadURL` in the browser on a click. It never downloads or installs anything itself.
public struct ReleaseInfo: Codable, Equatable, Sendable {
    public let version: String
    public let build: String?
    /// Lowest macOS version the release runs on, e.g. "14.0".
    public let minimumSystem: String?
    public let published: Date?
    /// Plain text (never interpreted as Markdown or HTML).
    public let notes: String
    /// Always `https`, with a host and no user name or password in it.
    public let downloadURL: URL

    public init(version: String, build: String? = nil, minimumSystem: String? = nil, published: Date? = nil,
                notes: String = "", downloadURL: URL) {
        self.version = version
        self.build = build
        self.minimumSystem = minimumSystem
        self.published = published
        self.notes = notes
        self.downloadURL = downloadURL
    }
}

public enum ReleaseFeedError: Error, Equatable, Sendable, CustomStringConvertible {
    case notJSON
    case tooLarge
    case missing(String)
    case invalid(String, String)

    public var description: String {
        switch self {
        case .notJSON: "The update feed isn't a JSON object."
        case .tooLarge: "The update feed is unexpectedly large."
        case .missing(let field): "The update feed has no \"\(field)\"."
        case .invalid(let field, let reason): "The update feed's \"\(field)\" \(reason)."
        }
    }
}

/// Parses and validates the JSON feed:
/// `{ "version", "build", "minimumSystem", "published", "notes", "downloadURL" }`.
/// Only `version` and `downloadURL` are required. Anything that would be shown or opened is checked,
/// so a broken or hostile feed is reported instead of displayed.
public enum ReleaseFeed {
    public static let maxBytes = 256 * 1024
    public static let maxNotesLength = 20_000
    static let maxTokenLength = 40
    static let maxURLLength = 2_048

    public static func parse(_ data: Data) throws(ReleaseFeedError) -> ReleaseInfo {
        guard data.count <= maxBytes else { throw .tooLarge }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let fields = object as? [String: Any] else { throw .notJSON }

        guard let rawVersion = fields["version"] else { throw .missing("version") }
        let version = try token(rawVersion, field: "version")
        guard version.contains(where: \.isNumber) else { throw .invalid("version", "has no number in it") }

        let build = try fields["build"].flatMap { value throws(ReleaseFeedError) -> String? in
            value is NSNull ? nil : try token(value, field: "build")
        }
        let minimumSystem = try optionalString(fields["minimumSystem"], field: "minimumSystem")
            .map { value throws(ReleaseFeedError) -> String in
                guard isSystemVersion(value) else { throw .invalid("minimumSystem", "isn't a macOS version like 14.0") }
                return value
            }
        let published = try optionalString(fields["published"], field: "published")
            .map { value throws(ReleaseFeedError) -> Date in
                guard let date = date(value) else { throw .invalid("published", "isn't an ISO 8601 date") }
                return date
            }
        let notes = cleanNotes(try optionalString(fields["notes"], field: "notes") ?? "")

        guard let rawLink = fields["downloadURL"] else { throw .missing("downloadURL") }
        guard let link = rawLink as? String else { throw .invalid("downloadURL", "isn't text") }
        let downloadURL = try secureLink(link)

        return ReleaseInfo(version: version, build: build, minimumSystem: minimumSystem, published: published,
                           notes: notes, downloadURL: downloadURL)
    }

    /// An `https` address with a host and no credentials, or an error saying why not.
    public static func secureLink(_ text: String, field: String = "downloadURL") throws(ReleaseFeedError) -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= maxURLLength, let url = URL(string: trimmed) else {
            throw .invalid(field, "isn't a web address")
        }
        guard url.scheme?.lowercased() == "https" else { throw .invalid(field, "must start with https://") }
        guard let host = url.host, !host.isEmpty else { throw .invalid(field, "has no host") }
        guard url.user == nil, url.password == nil else { throw .invalid(field, "must not contain a user name") }
        return url
    }

    // MARK: Field helpers

    static func optionalString(_ value: Any?, field: String) throws(ReleaseFeedError) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        guard let text = value as? String else { throw .invalid(field, "isn't text") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A short version-like token (`1.2.0`, `1.2.0-beta.1`, `52`); numbers are accepted for `build`.
    static func token(_ value: Any, field: String) throws(ReleaseFeedError) -> String {
        let text: String
        if let string = value as? String {
            text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let integer = Int(exactly: number.doubleValue), integer >= 0 {
            text = String(integer)
        } else {
            throw .invalid(field, "isn't text")
        }
        guard !text.isEmpty else { throw .missing(field) }
        guard text.count <= maxTokenLength,
              text.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".-+".unicodeScalars.contains($0)) })
        else { throw .invalid(field, "has unexpected characters") }
        return text
    }

    static func isSystemVersion(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return (1...3).contains(parts.count)
            && parts.allSatisfy { !$0.isEmpty && $0.count <= 3 && $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    static func date(_ text: String) -> Date? {
        let full = ISO8601DateFormatter()
        if let date = full.date(from: text) { return date }
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = full.date(from: text) { return date }
        full.formatOptions = [.withFullDate]
        return full.date(from: text)
    }

    /// Plain text: control characters other than newline and tab removed, length capped.
    static func cleanNotes(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var scalars = String.UnicodeScalarView()
        for scalar in normalized.unicodeScalars
        where scalar == "\n" || scalar == "\t" || !CharacterSet.controlCharacters.contains(scalar) {
            scalars.append(scalar)
        }
        let cleaned = String(scalars)
        guard cleaned.count > maxNotesLength else { return cleaned }
        return String(cleaned.prefix(maxNotesLength)) + "…"
    }
}
