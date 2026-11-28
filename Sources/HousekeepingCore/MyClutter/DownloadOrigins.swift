import Darwin
import Foundation

/// Where a downloaded file came from, read from its extended attributes. Read-only.
///
/// - `com.apple.metadata:kMDItemWhereFroms`: a property list array, usually the download URL and
///   the page it was downloaded from (the same data Spotlight shows as `kMDItemWhereFroms`).
/// - `com.apple.quarantine`: `flags;hex-timestamp;agent;uuid`, where agent is the app that saved it.
public enum DownloadOrigins {
    public static let whereFromsAttribute = "com.apple.metadata:kMDItemWhereFroms"
    public static let quarantineAttribute = "com.apple.quarantine"

    public struct Origin: Sendable, Equatable {
        public let whereFroms: [String]
        public let agent: String?
        public let downloaded: Date?
    }

    /// The grouping key for the Downloads lens: a site, an app, or unknown.
    public struct Source: Sendable, Hashable {
        public enum Kind: String, Sendable { case site, app, unknown }
        public let kind: Kind
        public let name: String

        public var id: String { "downloads.\(kind.rawValue).\(name)" }
        public static let unknown = Source(kind: .unknown, name: "Unknown Source")
    }

    public static func origin(of path: String) -> Origin {
        var whereFroms: [String] = []
        if let data = attribute(whereFromsAttribute, of: path),
           let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any] {
            whereFroms = list.compactMap { $0 as? String }.filter { !$0.isEmpty }
        }
        var agent: String?
        var downloaded: Date?
        if let data = attribute(quarantineAttribute, of: path) {
            let fields = String(decoding: data, as: UTF8.self).split(separator: ";", omittingEmptySubsequences: false)
            if fields.count > 1, let seconds = UInt64(fields[1], radix: 16), seconds > 0 {
                downloaded = Date(timeIntervalSince1970: TimeInterval(seconds))
            }
            if fields.count > 2 {
                let name = fields[2].trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { agent = name }
            }
        }
        return Origin(whereFroms: whereFroms, agent: agent, downloaded: downloaded)
    }

    /// The page a file was downloaded from (falling back to the download URL), else the saving app.
    public static func source(of origin: Origin) -> Source {
        let hosts = origin.whereFroms.compactMap(host)
        // The referring page (second entry) names the site better than a CDN download host.
        if let site = hosts.count > 1 ? hosts[1] : hosts.first { return Source(kind: .site, name: site) }
        if let agent = origin.agent { return Source(kind: .app, name: appName(agent)) }
        return .unknown
    }

    static func host(_ string: String) -> String? {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    static func appName(_ agent: String) -> String {
        switch agent.lowercased() {
        case "sharingd": "AirDrop"
        case "com.apple.safari": "Safari"
        case "com.apple.mail": "Mail"
        default: agent
        }
    }

    /// Reads one extended attribute without following symlinks. Nil when absent or unreadable.
    static func attribute(_ name: String, of path: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        guard read >= 0 else { return nil }
        return data.prefix(read)
    }
}
