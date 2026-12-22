import Foundation

/// Something Space Lens can scan: the home folder, a volume, or a chosen folder.
public struct SpaceTarget: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable { case home, startupDisk, volume, folder }

    public let kind: Kind
    public let url: URL
    public let name: String
    public var id: String { "\(kind)|\(url.path)" }

    public init(kind: Kind, url: URL, name: String) {
        self.kind = kind
        self.url = url
        self.name = name
    }
}

public enum SpaceTargetError: Error, Equatable, Sendable, CustomStringConvertible {
    case notAFolder(String)
#if HOUSEKEEPER_DEV
    case outsideDevelopmentRoot(String)
#endif

    public var description: String {
        switch self {
        case .notAFolder(let path): return "Not a folder: \(path)"
#if HOUSEKEEPER_DEV
        case .outsideDevelopmentRoot(let path): return "Development root is set, so only folders inside it can be scanned: \(path)"
#endif
        }
    }
}

public enum SpaceTargets {
    /// Home, the startup disk and other local volumes. In development builds under HK_ROOT, the "volumes" are
    /// the fixture root and the folders in its `/Volumes`.
    public static func available(roots: Roots) -> [SpaceTarget] {
        var targets = [SpaceTarget(kind: .home, url: roots.home, name: "Home")]
#if HOUSEKEEPER_DEV
        if roots.isOverridden {
            targets.append(SpaceTarget(kind: .startupDisk, url: roots.root, name: "Startup Disk"))
            let volumes = (try? DirectoryListing.list(roots.path("/Volumes")).get()) ?? []
            for entry in volumes.filter(\.isDirectory).sorted(by: { $0.name < $1.name }) {
                targets.append(SpaceTarget(kind: .volume, url: entry.url, name: entry.name))
            }
            return targets
        }
#endif
        let startupName = VolumeUsage.of(roots.root)?.name ?? "Macintosh HD"
        targets.append(SpaceTarget(kind: .startupDisk, url: roots.root, name: startupName))
        let keys: [URLResourceKey] = [.volumeIsLocalKey, .volumeIsBrowsableKey, .volumeLocalizedNameKey]
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                                            options: [.skipHiddenVolumes]) ?? []
        for url in mounted where url.path != "/" {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.volumeIsLocal == true, values.volumeIsBrowsable != false else { continue }
            targets.append(SpaceTarget(kind: .volume, url: url, name: values.volumeLocalizedName ?? url.lastPathComponent))
        }
        return targets
    }

    /// A folder the user picked. Data-volume paths are shown under their familiar names; in development builds
    /// with HK_ROOT set, folders outside the development root are refused.
    public static func folder(_ url: URL, roots: Roots, firmlinks: FirmlinkMap) -> Result<SpaceTarget, SpaceTargetError> {
        let path = firmlinks.canonical(url.path)
        guard PathUtils.isDirectory(PathUtils.realPath(path) ?? path) else { return .failure(.notAFolder(path)) }
#if HOUSEKEEPER_DEV
        if roots.isOverridden {
            let root = PathUtils.resolvePartially(roots.root.path)
            guard PathUtils.isInside(PathUtils.realPath(path) ?? path, root) else {
                return .failure(.outsideDevelopmentRoot(path))
            }
        }
#endif
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        if PathUtils.normalize(path) == PathUtils.normalize(roots.home.path) {
            return .success(SpaceTarget(kind: .home, url: roots.home, name: "Home"))
        }
        return .success(SpaceTarget(kind: .folder, url: folder, name: folder.lastPathComponent))
    }
}

/// A stable identity for the volume that holds a path. The volume UUID survives a rename or
/// remount; a different disk mounted at the same path gets a different identity.
public enum VolumeIdentity {
    public static func stableID(for url: URL) -> String {
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        if let values = try? fresh.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeIdentifierKey]) {
            if let uuid = values.volumeUUIDString?.trimmingCharacters(in: .whitespacesAndNewlines), !uuid.isEmpty {
                return "volume:\(uuid.uppercased())"
            }
            if let identifier = values.volumeIdentifier {
                return "volume:\(hex(identifier))"
            }
        }
        return "path:\(PathUtils.normalize(fresh.path))"
    }

    private static func hex(_ value: Any) -> String {
        if let data = value as? Data {
            return data.map { String(format: "%02x", $0) }.joined()
        }
        if let data = value as? NSData {
            return (data as Data).map { String(format: "%02x", $0) }.joined()
        }
        return String(describing: value).filter(\.isLetter)
    }
}

/// Capacity of the volume holding a path (read-only), with the stable volume identity and the time
/// the reading was taken.
public struct VolumeUsage: Sendable, Equatable {
    public let name: String
    public let total: Int64
    /// Space available for important use (Finder's figure), falling back to plain free space when unavailable.
    public let available: Int64
    /// Plain free space (`volumeAvailableCapacityKey`), without purgeable space; nil when unknown.
    public let plainAvailable: Int64?
    /// Stable identity of the volume (UUID when macOS provides one).
    public let volumeIdentifier: String
    /// When this reading was taken.
    public let capturedAt: Date
    private let hasReliableImportant: Bool

    public var used: Int64 { max(0, total - available) }

    /// Space macOS can purge automatically (`available - plainAvailable`), nil when either figure is unreliable.
    public var purgeable: Int64? {
        guard hasReliableImportant, available > 0, let plainAvailable else { return nil }
        return max(0, available - plainAvailable)
    }

    public init(name: String, total: Int64, available: Int64, plainAvailable: Int64? = nil,
                volumeIdentifier: String = "", capturedAt: Date = Date()) {
        self.name = name
        self.total = total
        self.available = available
        self.plainAvailable = plainAvailable
        self.volumeIdentifier = volumeIdentifier
        self.capturedAt = capturedAt
        self.hasReliableImportant = available > 0 && plainAvailable != nil
    }

    private init(name: String, total: Int64, available: Int64, plainAvailable: Int64?,
                 volumeIdentifier: String, capturedAt: Date, hasReliableImportant: Bool) {
        self.name = name
        self.total = total
        self.available = available
        self.plainAvailable = plainAvailable
        self.volumeIdentifier = volumeIdentifier
        self.capturedAt = capturedAt
        self.hasReliableImportant = hasReliableImportant
    }

    public static func of(_ url: URL, now: Date = Date()) -> VolumeUsage? {
        // Fresh URL: URL objects cache resource values across reads.
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeLocalizedNameKey,
            .volumeUUIDStringKey,
            .volumeIdentifierKey
        ]
        do {
            let values = try fresh.resourceValues(forKeys: keys)
            guard let total = values.volumeTotalCapacity else { return nil }
            let important = values.volumeAvailableCapacityForImportantUsage
            let plain = values.volumeAvailableCapacity.map(Int64.init)
            guard let available = DiskStatus.preferredAvailable(important: important, plain: plain) else { return nil }
            let identifier: String
            if let uuid = values.volumeUUIDString?.trimmingCharacters(in: .whitespacesAndNewlines), !uuid.isEmpty {
                identifier = "volume:\(uuid.uppercased())"
            } else {
                identifier = VolumeIdentity.stableID(for: url)
            }
            return VolumeUsage(
                name: values.volumeLocalizedName ?? fresh.lastPathComponent,
                total: Int64(total),
                available: available,
                plainAvailable: plain,
                volumeIdentifier: identifier,
                capturedAt: now,
                hasReliableImportant: (important ?? 0) > 0
            )
        } catch {
            coreLog.notice("volume usage unavailable for \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
