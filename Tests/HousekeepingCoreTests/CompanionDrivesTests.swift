import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Companion external drives")
struct CompanionDrivesTests {
    private func volume(_ path: String, internal isInternal: Bool?, removable: Bool = false, ejectable: Bool = false,
                        local: Bool = true, browsable: Bool = true, root: Bool = false, diskImage: Bool = false,
                        device: String? = nil, deviceName: String? = nil) -> VolumeCandidate {
        var candidate = VolumeCandidate(url: URL(fileURLWithPath: path), name: (path as NSString).lastPathComponent,
                                        isInternal: isInternal)
        candidate.isRemovable = removable
        candidate.isEjectable = ejectable
        candidate.isLocal = local
        candidate.isBrowsable = browsable
        candidate.isRootFileSystem = root
        candidate.isDiskImage = diskImage
        candidate.deviceID = device
        candidate.deviceName = deviceName
        candidate.total = 1_000_000_000_000
        candidate.available = 400_000_000_000
        return candidate
    }

    /// Modelled on a real `mountedVolumeURLs` listing plus the other kinds of volume a Mac can have.
    private var mounted: [VolumeCandidate] {
        [
            volume("/", internal: true, root: true),
            volume("/System/Volumes/VM", internal: true, browsable: false),
            volume("/System/Volumes/Preboot", internal: true, browsable: false),
            volume("/System/Volumes/Data", internal: true, browsable: false),
            volume("/System/Volumes/Data/home", internal: nil, local: false, browsable: false),
            volume("/Volumes/Recovery", internal: true, browsable: false),
            volume("/Volumes/Second Internal", internal: true),
            volume("/Volumes/Storage", internal: false, device: "usb-1", deviceName: "Samsung PSSD T7"),
            volume("/Volumes/Samsung T7 ", internal: false, device: "usb-1", deviceName: "Samsung PSSD T7"),
            volume("/Volumes/Models", internal: false, device: "usb-1", deviceName: "Samsung PSSD T7"),
            volume("/private/var/run/com.apple.security.cryptexd/mnt/Toolchain", internal: nil, removable: true,
                   ejectable: true, browsable: false),
            volume("/Volumes/Installer", internal: false, removable: true, ejectable: true, diskImage: true),
            volume("/Volumes/Team Share", internal: nil, local: false),
            volume("/Volumes/SD Card", internal: true, removable: true, ejectable: true),
            volume("/Volumes/.timemachine", internal: false),
            volume("/Volumes/com.apple.TimeMachine.localsnapshots/Backups.backupdb/x", internal: true),
            volume("/Volumes/Mystery Stick", internal: nil, ejectable: true),
            volume("/Volumes/Mystery Fixed", internal: nil),
        ]
    }

    @Test func keepsOnlyExternalUserVolumes() {
        let kept = mounted.filter { ExternalDrives.isExternal($0) }.map(\.url.path)
        #expect(kept == ["/Volumes/Storage", "/Volumes/Samsung T7 ", "/Volumes/Models", "/Volumes/SD Card",
                         "/Volumes/Mystery Stick"])
    }

    @Test(arguments: ["/", "/System/Volumes/Data", "/Volumes/Recovery", "/Volumes/Second Internal",
                      "/Volumes/Installer", "/Volumes/Team Share", "/Volumes/.timemachine",
                      "/private/var/run/com.apple.security.cryptexd/mnt/Toolchain"])
    func neverAnInternalOrSystemVolume(path: String) throws {
        let candidate = try #require(mounted.first { $0.url.path == path })
        #expect(!ExternalDrives.isExternal(candidate))
    }

    @Test func groupsVolumesOfOneDevice() throws {
        let drives = ExternalDrives.drives(from: mounted)
        #expect(drives.map(\.name) == ["Mystery Stick", "Samsung PSSD T7", "SD Card"])
        let samsung = try #require(drives.first { $0.id == "usb-1" })
        #expect(samsung.volumes.map(\.name) == ["Models", "Samsung T7", "Storage"]) // trimmed, sorted
        #expect(samsung.ejectURL.path == "/Volumes/Models")
        #expect(samsung.available == 400_000_000_000)
    }

    @Test func singleVolumeDriveUsesTheVolumeName() {
        let drives = ExternalDrives.drives(from: [volume("/Volumes/Field Recorder ", internal: false, device: "d",
                                                         deviceName: "Acme Card Reader")])
        #expect(drives.map(\.name) == ["Field Recorder"])
    }

    @Test func noDrivesWhenOnlyInternal() {
        #expect(ExternalDrives.drives(from: mounted.filter { $0.isInternal == true && !$0.isRemovable }).isEmpty)
        #expect(ExternalDrives.drives(from: []).isEmpty)
    }

    @Test func deviceNameJoinsVendorAndModel() {
        #expect(ExternalDrives.deviceName(vendor: "Samsung", model: "PSSD T7") == "Samsung PSSD T7")
        #expect(ExternalDrives.deviceName(vendor: "", model: "Card Reader") == "Card Reader")
        #expect(ExternalDrives.deviceName(vendor: nil, model: nil) == nil)
    }

    @Test func fixtureVolumesStandInForDrives() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("/Volumes/Archive SSD/.hk-capacity", contents: Data("2000 1500".utf8))
        try fixture.file("/Volumes/Archive SSD/Backups/a.bin", bytes: 10)
        try fixture.dir("/Volumes/Field Recorder")
        try fixture.dir("/Volumes/.hidden")
        try fixture.file("/Volumes/stray-file", bytes: 10)
        try fixture.symlink("/Volumes/Macintosh HD", to: fixture.root.path)
        let drives = ExternalDrives.list(roots: fixture.roots)
        #expect(drives.map(\.name) == ["Archive SSD", "Field Recorder"])
        #expect(drives[0].total == 2000 && drives[0].available == 1500)
        #expect(drives[1].total > 0)
        #expect(drives.allSatisfy { $0.ejectURL.path.hasPrefix(fixture.root.path) })
    }

    @Test func fixtureWithoutVolumesHasNoDrives() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(ExternalDrives.list(roots: fixture.roots).isEmpty)
    }

    @Test func realMountedVolumesNeverIncludeTheStartupDisk() {
        let drives = ExternalDrives.list(roots: .system)
        #expect(drives.flatMap(\.volumes).allSatisfy { $0.url.path.hasPrefix("/Volumes/") && $0.url.path != "/" })
    }
}
