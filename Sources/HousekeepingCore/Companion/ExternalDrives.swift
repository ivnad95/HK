import DiskArbitration
import Foundation

/// A mounted volume as macOS describes it; the input to the external-drive filter.
public struct VolumeCandidate: Sendable, Equatable {
    public var url: URL
    public var name: String
    /// nil when macOS doesn't know the bus (`volumeIsInternal`).
    public var isInternal: Bool?
    public var isRemovable = false
    public var isEjectable = false
    public var isLocal = true
    public var isBrowsable = true
    public var isRootFileSystem = false
    public var isDiskImage = false
    /// The physical device (IOKit device path or whole-disk BSD name); volumes on one device eject together.
    public var deviceID: String?
    public var deviceName: String?
    public var total: Int64 = 0
    public var available: Int64 = 0

    public init(url: URL, name: String, isInternal: Bool?) {
        self.url = url
        self.name = name
        self.isInternal = isInternal
    }
}

public struct ExternalVolume: Sendable, Equatable, Identifiable {
    public let url: URL
    public let name: String
    public let total: Int64
    public let available: Int64
    public var id: String { url.path }
}

/// A connected external drive: one physical device with one or more mounted volumes.
public struct ExternalDrive: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let volumes: [ExternalVolume]

    /// Ejecting any volume of a device unmounts every volume on it and ejects the device.
    public var ejectURL: URL { volumes[0].url }
    public var available: Int64 { volumes.map(\.available).max() ?? 0 }
    public var total: Int64 { volumes.map(\.total).max() ?? 0 }
}

public enum ExternalDrives {
    /// External, user-visible, physical volumes only. Never the startup disk, its system volumes,
    /// internal disks, hidden or network volumes, disk images or nested mounts.
    public static func isExternal(_ volume: VolumeCandidate, volumesFolder: String = "/Volumes") -> Bool {
        let path = PathUtils.normalize(volume.url.path)
        let name = (path as NSString).lastPathComponent
        guard (path as NSString).deletingLastPathComponent == PathUtils.normalize(volumesFolder),
              !name.isEmpty, !name.hasPrefix(".") else { return false }
        guard !volume.isRootFileSystem, volume.isBrowsable, volume.isLocal, !volume.isDiskImage else { return false }
        switch volume.isInternal {
        case false?: return true
        // Removable media in a built-in reader (e.g. an SD card) counts as external.
        case true?: return volume.isRemovable
        case nil: return volume.isRemovable || volume.isEjectable
        }
    }

    /// Filters and groups volumes by device, sorted by name.
    public static func drives(from candidates: [VolumeCandidate], volumesFolder: String = "/Volumes") -> [ExternalDrive] {
        var order: [String] = []
        var byDevice: [String: [VolumeCandidate]] = [:]
        for candidate in candidates where isExternal(candidate, volumesFolder: volumesFolder) {
            let key = candidate.deviceID ?? candidate.url.path
            if byDevice[key] == nil { order.append(key) }
            byDevice[key, default: []].append(candidate)
        }
        return order.map { key in
            let volumes = byDevice[key, default: []].sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let name = volumes.count > 1 ? (volumes[0].deviceName ?? volumes[0].name) : volumes[0].name
            return ExternalDrive(id: key, name: name.trimmingCharacters(in: .whitespaces), volumes: volumes.map {
                ExternalVolume(url: $0.url, name: $0.name.trimmingCharacters(in: .whitespaces),
                               total: $0.total, available: $0.available)
            })
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Connected external drives. In development builds under HK_ROOT, the folders in the fixture's `/Volumes`
    /// are listed as drives instead.
    public static func list(roots: Roots) -> [ExternalDrive] {
#if HOUSEKEEPER_DEV
        if roots.isOverridden {
            return drives(from: fixtureCandidates(roots: roots), volumesFolder: roots.path("/Volumes").path)
        }
#endif
        return drives(from: mountedCandidates())
    }

    // MARK: Readers

    static let volumeKeys: [URLResourceKey] = [
        .volumeLocalizedNameKey, .volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsLocalKey,
        .volumeIsBrowsableKey, .volumeIsRootFileSystemKey,
    ]
    static let capacityKeys: Set<URLResourceKey> = [
        .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
    ]

    /// M19: flags first for every mount (hidden system volumes skipped), capacity only for the few that could be an
    /// external drive, so a stalled network share is never asked for its free space. Idea from Stats (MIT).
    static func mountedCandidates() -> [VolumeCandidate] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: volumeKeys,
                                                         options: [.skipHiddenVolumes]) ?? []
        let session = DASessionCreate(kCFAllocatorDefault)
        return urls.compactMap { url in
            let values: URLResourceValues
            do { values = try url.resourceValues(forKeys: Set(volumeKeys)) } catch {
                coreLog.notice("volume \(url.path, privacy: .public) unreadable: \(error.localizedDescription, privacy: .public)")
                return nil
            }
            var candidate = VolumeCandidate(url: url, name: values.volumeLocalizedName ?? url.lastPathComponent,
                                            isInternal: values.volumeIsInternal)
            candidate.isRemovable = values.volumeIsRemovable ?? false
            candidate.isEjectable = values.volumeIsEjectable ?? false
            candidate.isLocal = values.volumeIsLocal ?? false
            candidate.isBrowsable = values.volumeIsBrowsable ?? false
            candidate.isRootFileSystem = values.volumeIsRootFileSystem ?? false
            // Only these can pass `isExternal`; the rest are dropped there without needing a size.
            guard url.path.hasPrefix("/Volumes/"), candidate.isLocal, candidate.isBrowsable,
                  !candidate.isRootFileSystem else { return candidate }
            if let capacity = try? url.resourceValues(forKeys: Self.capacityKeys) {
                candidate.total = Int64(capacity.volumeTotalCapacity ?? 0)
                candidate.available = DiskStatus.preferredAvailable(
                    important: capacity.volumeAvailableCapacityForImportantUsage,
                    plain: capacity.volumeAvailableCapacity.map(Int64.init)) ?? 0
            }
            if let session { describeDevice(&candidate, session: session) }
            return candidate
        }
    }

    /// Device identity and model from Disk Arbitration (read-only).
    private static func describeDevice(_ candidate: inout VolumeCandidate, session: DASession) {
        guard let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, candidate.url as CFURL) else { return }
        let description = DADiskCopyDescription(disk) as? [String: Any] ?? [:]
        let model = (description[kDADiskDescriptionDeviceModelKey as String] as? String)?.trimmingCharacters(in: .whitespaces)
        let vendor = (description[kDADiskDescriptionDeviceVendorKey as String] as? String)?.trimmingCharacters(in: .whitespaces)
        let transport = description[kDADiskDescriptionDeviceProtocolKey as String] as? String
        candidate.isDiskImage = model == "Disk Image" || transport == "Virtual Interface"
        candidate.deviceName = deviceName(vendor: vendor, model: model)
        if let path = description[kDADiskDescriptionDevicePathKey as String] as? String, !path.isEmpty {
            candidate.deviceID = path
        } else if let whole = DADiskCopyWholeDisk(disk), let bsd = DADiskGetBSDName(whole) {
            candidate.deviceID = withExtendedLifetime(whole) { String(cString: bsd) }
        }
    }

    static func deviceName(vendor: String?, model: String?) -> String? {
        let parts = [vendor, model].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

#if HOUSEKEEPER_DEV
    /// Fixture drives (development builds only): each folder in `$HK_ROOT/Volumes`. An optional `.hk-capacity` file
    /// ("<total> <available>" in bytes) gives it a size; otherwise the fixture disk's is used.
    static func fixtureCandidates(roots: Roots) -> [VolumeCandidate] {
        guard case .success(let entries) = DirectoryListing.list(roots.path("/Volumes")) else { return [] }
        let disk = DiskStatus.read(roots.root)
        return entries.filter { $0.isDirectory && !$0.isSymlink }.map { entry in
            var candidate = VolumeCandidate(url: entry.url, name: entry.name, isInternal: false)
            let capacity = (try? String(contentsOf: entry.url.appendingPathComponent(".hk-capacity"), encoding: .utf8))
                .map { $0.split(whereSeparator: \.isWhitespace).compactMap { Int64($0) } } ?? []
            candidate.total = capacity.count == 2 ? capacity[0] : disk?.total ?? 0
            candidate.available = capacity.count == 2 ? capacity[1] : disk?.available ?? 0
            candidate.isRemovable = true
            candidate.isEjectable = true
            return candidate
        }
    }
#endif
}
