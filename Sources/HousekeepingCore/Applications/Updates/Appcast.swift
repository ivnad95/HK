import Foundation

/// One release in a Sparkle appcast.
public struct AppcastItem: Sendable, Equatable {
    public var title: String?
    /// `sparkle:version`: the build number Sparkle compares with `CFBundleVersion`.
    public var version: String?
    /// `sparkle:shortVersionString`: the version people see.
    public var shortVersion: String?
    public var date: Date?
    /// Download size in bytes (`enclosure length`).
    public var length: Int64?
    public var downloadURL: URL?
    public var releaseNotesURL: URL?
    /// The product page (`<link>`).
    public var infoURL: URL?
    /// Plain-text release notes from `<description>` (HTML removed).
    public var notes: String?
    public var minimumSystemVersion: String?
    /// Non-default channels (e.g. "beta") are skipped.
    public var channel: String?
    /// `sparkle:os` on the enclosure, e.g. "macos" or "windows".
    public var os: String?

    public init() {}

    public var displayVersion: String? { shortVersion ?? version }
}

public enum AppcastError: Error, Sendable, CustomStringConvertible {
    case malformed(String)
    case noItems

    public var description: String {
        switch self {
        case .malformed(let reason): "The update feed couldn't be read (\(reason))."
        case .noItems: "The update feed lists no releases."
        }
    }
}

/// Parses Sparkle appcasts (RSS 2.0 with the Sparkle namespace) with `XMLParser`.
public enum Appcast {
    public static func parse(_ data: Data) throws(AppcastError) -> [AppcastItem] {
        let delegate = AppcastParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw .malformed(parser.parserError?.localizedDescription ?? "invalid XML")
        }
        guard !delegate.items.isEmpty else { throw .noItems }
        return delegate.items
    }

    /// The newest release this Mac can run: default channel, macOS, minimum system met.
    public static func newest(_ items: [AppcastItem],
                              systemVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> AppcastItem? {
        let system = "\(systemVersion.majorVersion).\(systemVersion.minorVersion).\(systemVersion.patchVersion)"
        let eligible = items.filter { item in
            guard item.channel == nil, item.displayVersion != nil else { return false }
            if let os = item.os?.lowercased(), !os.hasPrefix("mac") { return false }
            if let minimum = item.minimumSystemVersion, VersionComparator.isNewer(minimum, than: system) { return false }
            return true
        }
        return eligible.max { lhs, rhs in
            VersionComparator.compare(lhs.version ?? lhs.shortVersion ?? "", rhs.version ?? rhs.shortVersion ?? "") == .orderedAscending
        }
    }

    /// Whether `item` is newer than the installed app, comparing build numbers when both sides
    /// have one (as Sparkle does) and visible versions otherwise.
    public static func isUpdate(_ item: AppcastItem, build: String?, version: String?) -> Bool {
        if let itemBuild = item.version, let build { return VersionComparator.isNewer(itemBuild, than: build) }
        if let itemVersion = item.shortVersion ?? item.version, let version {
            return VersionComparator.isNewer(itemVersion, than: version)
        }
        return false
    }

    static func parseDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz",
                       "dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm Z", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    /// Release notes are often HTML in CDATA; keep readable text only.
    static func plainText(_ html: String) -> String? {
        var text = html.replacingOccurrences(of: #"<(br|/p|/li|/h\d)\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"<li[^>]*>"#, with: "• ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let joined = lines.joined(separator: "\n")
        guard !joined.isEmpty else { return nil }
        return joined.count > 1_200 ? String(joined.prefix(1_200)) + "…" : joined
    }
}

/// SAX-style delegate. Element names are matched by local name, so the namespace prefix
/// (normally `sparkle:`) doesn't matter.
private final class AppcastParserDelegate: NSObject, XMLParserDelegate {
    var items: [AppcastItem] = []
    private var current: AppcastItem?
    private var text = ""
    /// Inside `<description>`, XHTML child elements are kept as text rather than parsed.
    private var insideDescription = false

    static func local(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = Self.local(elementName)
        if insideDescription { text += "<\(name)>"; return }
        text = ""
        if name == "description" { insideDescription = current != nil }
        if name == "item" { current = AppcastItem(); return }
        guard current != nil, name == "enclosure" else { return }
        var attrs: [String: String] = [:]
        for (key, value) in attributes { attrs[Self.local(key)] = value }
        if let url = attrs["url"].flatMap(URL.init(string:)) { current?.downloadURL = url }
        if let length = attrs["length"].flatMap({ Int64($0) }), length > 0 { current?.length = length }
        if let version = attrs["version"], current?.version == nil { current?.version = version }
        if let short = attrs["shortVersionString"], current?.shortVersion == nil { current?.shortVersion = short }
        if let os = attrs["os"] { current?.os = os }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { text += String(decoding: CDATABlock, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = Self.local(elementName)
        if insideDescription && name != "description" { text += "</\(name)>"; return }
        insideDescription = false
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        guard var item = current else { return }
        switch name {
        case "item":
            items.append(item)
            current = nil
            return
        case "title": item.title = value
        case "version": if !value.isEmpty { item.version = value }
        case "shortVersionString": if !value.isEmpty { item.shortVersion = value }
        case "pubDate": item.date = Appcast.parseDate(value)
        case "releaseNotesLink", "fullReleaseNotesLink":
            if item.releaseNotesURL == nil { item.releaseNotesURL = URL(string: value) }
        case "link": item.infoURL = URL(string: value)
        case "description": item.notes = Appcast.plainText(value)
        case "minimumSystemVersion": item.minimumSystemVersion = value
        case "channel": item.channel = value.isEmpty ? nil : value
        default: return
        }
        current = item
    }
}
