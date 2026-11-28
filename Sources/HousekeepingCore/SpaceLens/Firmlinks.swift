import Foundation

/// The startup disk's firmlinks: folders such as `/Users` or `/Applications` that live on the
/// data volume (mounted at `/System/Volumes/Data`) but appear at their familiar paths on `/`.
///
/// Space Lens shows the familiar view: a walk from `/` reaches data-volume folders through the
/// firmlinks, and never enters `/System/Volumes/Data` itself, so nothing is counted twice.
/// (The walker never crosses mount points either; the exclusion makes the rule explicit and
/// also covers fixture trees, where the data volume is just a folder.)
public struct FirmlinkMap: Sendable, Equatable {
    public struct Link: Sendable, Equatable {
        /// Absolute path on the system volume, e.g. `/Users`.
        public let source: String
        /// Path relative to the data volume root, e.g. `Users`.
        public let target: String

        public init(source: String, target: String) {
            self.source = source
            self.target = target
        }
    }

    public static let listPath = "/usr/share/firmlinks"
    public static let dataVolumePath = "/System/Volumes/Data"

    public let links: [Link]
    public let dataVolume: String

    public init(links: [Link], dataVolume: String = FirmlinkMap.dataVolumePath) {
        // Longest target first, so nested firmlinks (e.g. /usr/local inside /usr) win.
        self.links = links.sorted { $0.target.count > $1.target.count }
        self.dataVolume = PathUtils.normalize(dataVolume)
    }

    /// Parses the `source<TAB>target` lines of `/usr/share/firmlinks`.
    public static func parse(_ text: String, dataVolume: String = FirmlinkMap.dataVolumePath) -> FirmlinkMap {
        let links = text.split(whereSeparator: \.isNewline).compactMap { line -> Link? in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: true)
            guard fields.count == 2, fields[0].hasPrefix("/") else { return nil }
            let target = fields[1].trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard !target.isEmpty else { return nil }
            return Link(source: PathUtils.normalize(String(fields[0])), target: target)
        }
        return FirmlinkMap(links: links, dataVolume: dataVolume)
    }

    /// This Mac's firmlinks, read (read-only) from `/usr/share/firmlinks`. Empty if unavailable.
    public static func system() -> FirmlinkMap {
        do {
            return parse(try String(contentsOfFile: listPath, encoding: .utf8))
        } catch {
            coreLog.notice("firmlinks unavailable: \(error.localizedDescription, privacy: .public)")
            return FirmlinkMap(links: [])
        }
    }

    /// The same map re-based into `roots` (fixture trees) with symlinks such as /tmp resolved,
    /// so its paths compare directly with the walker's real paths.
    public func rebased(_ roots: Roots) -> FirmlinkMap {
        let resolve = { (path: String) in PathUtils.resolvePartially(roots.path(path).path) }
        return FirmlinkMap(links: links.map { Link(source: resolve($0.source), target: $0.target) },
                           dataVolume: resolve(dataVolume))
    }

    /// `/System/Volumes/Data/Users/me` → `/Users/me`: the familiar path of a data-volume location.
    public func canonical(_ path: String) -> String {
        let normalized = PathUtils.normalize(path)
        guard PathUtils.isStrictlyInside(normalized, dataVolume) else { return normalized }
        let relative = String(normalized.dropFirst(dataVolume.count + 1))
        for link in links where relative == link.target || relative.hasPrefix(link.target + "/") {
            return link.source + relative.dropFirst(link.target.count)
        }
        return normalized
    }

    /// Paths a walk from `root` must not enter so firmlinked folders are counted once, under
    /// their familiar names: the data volume, whenever the walk would also reach a firmlink.
    public func exclusions(forWalkFrom root: String) -> [String] {
        let root = PathUtils.normalize(root)
        guard PathUtils.isStrictlyInside(dataVolume, root),
              links.contains(where: { PathUtils.isInside($0.source, root) }) else { return [] }
        return [dataVolume]
    }
}
