import Foundation

/// macOS's own record of which app a container belongs to: `~/Library/Containers/<UUID>/` carries a
/// `.com.apple.containermanagerd.metadata.plist` whose `MCMMetadataIdentifier` is the bundle ID. Callers read it
/// only with Full Disk Access (other apps' containers prompt otherwise). M19; idea from WonderBox (MIT).
enum ContainerMetadata {
    static let fileName = ".com.apple.containermanagerd.metadata.plist"

    /// The container's bundle ID: its folder name, or for a UUID-named folder the identifier in the metadata file.
    static func identifier(of container: ListedEntry) -> String {
        guard UUID(uuidString: container.name) != nil,
              let plist = BoundedPlist.read(container.url.appendingPathComponent(fileName).path),
              let identifier = plist["MCMMetadataIdentifier"] as? String, !identifier.isEmpty else { return container.name }
        return identifier
    }
}
