import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

@Suite("SpaceLens coverage")
struct SpaceCoverageTests {
    @Test func homeFolderScanSeparatesMeasuredFromOutsideScope() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("~/Documents/movie.bin", bytes: 200_000)
        try fx.file("~/Downloads/archive.bin", bytes: 100_000)
        let tree = SpaceScanner.keepingAll.scan(fx.home, name: "Home")
        let target = SpaceTarget(kind: .home, url: fx.home, name: "Home")
        let usage = VolumeUsage(name: "Macintosh HD", total: 500_000_000_000, available: 120_000_000_000, plainAvailable: 80_000_000_000)

        let coverage = SpaceCoverage(tree: tree, target: target, usage: usage)

        #expect(coverage.targetKind == .home)
        #expect(coverage.scopeLabel == "Home folder")
        #expect(coverage.state == .complete)
        #expect(coverage.isComplete)
        #expect(coverage.measuredBytes == tree.root.size)
        #expect(coverage.measuredFiles == 2)
        #expect(coverage.totalBytes == 500_000_000_000)
        #expect(coverage.availableBytes == 120_000_000_000)
        #expect(coverage.plainFreeBytes == 80_000_000_000)
        #expect(coverage.purgeableBytes == 40_000_000_000)
        #expect(coverage.usedBytes == 380_000_000_000)
        #expect(coverage.outsideScopeBytes == 380_000_000_000 - tree.root.size)
        // Purgeable is already part of Finder-available space, never added on top.
        #expect((coverage.usedBytes ?? 0) + (coverage.availableBytes ?? 0) == coverage.totalBytes)
    }

    @Test func startupAndVolumeAccountingRespectsPurgeableComparability() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/root/data.bin", bytes: 64_000)
        let tree = SpaceScanner.keepingAll.scan(fx.resolve("/root"), name: "Macintosh HD")
        let startup = SpaceTarget(kind: .startupDisk, url: URL(fileURLWithPath: "/"), name: "Macintosh HD")
        let live = DiskStatus(name: "Macintosh HD", total: 1_000_000_000_000, available: 250_000_000_000, plainAvailable: 200_000_000_000)

        let withLive = SpaceCoverage(tree: tree, target: startup, usage: nil, diskStatus: live)
        #expect(withLive.targetKind == .startupDisk)
        #expect(withLive.scopeLabel == "Startup disk")
        #expect(withLive.availableBytes == 250_000_000_000)
        #expect(withLive.plainFreeBytes == 200_000_000_000)
        #expect(withLive.purgeableBytes == 50_000_000_000)
        #expect(withLive.usedBytes == 750_000_000_000)
        #expect(withLive.outsideScopeBytes == 750_000_000_000 - tree.root.size)

        // When plain free is unavailable, purgeable must stay nil (never fabricated as 0 B).
        let external = SpaceTarget(kind: .volume, url: fx.resolve("/Volumes/Backup"), name: "Backup")
        let externalUsage = VolumeUsage(name: "Backup", total: 400_000_000_000, available: 100_000_000_000)
        #expect(externalUsage.purgeable == nil)
        let withoutPlain = SpaceCoverage(tree: tree, target: external, usage: externalUsage)
        #expect(withoutPlain.targetKind == .volume)
        #expect(withoutPlain.scopeLabel == "External volume")
        #expect(withoutPlain.availableBytes == 100_000_000_000)
        #expect(withoutPlain.plainFreeBytes == nil)
        #expect(withoutPlain.purgeableBytes == nil)

        // Real-volume read uses fresh URL and matches DiskStatus.preferredAvailable semantics.
        let realUsage = VolumeUsage.of(URL(fileURLWithPath: "/"))
        #expect(realUsage != nil)
        #expect((realUsage?.total ?? 0) > 0)
    }

    @Test func permissionDenialCoversRootEPERMAndSubfolderPrivacyDenied() {
        var rootStats = SpaceScanStats()
        rootStats.rootError = EPERM
        rootStats.unreadable = 1
        rootStats.privacyDenied = 1
        let rootDeniedTree = SpaceTree.unreadableRoot(URL(fileURLWithPath: "/Users/me/Mail"), name: "Mail", stats: rootStats)
        let folderTarget = SpaceTarget(kind: .folder, url: URL(fileURLWithPath: "/Users/me/Mail"), name: "Mail")

        let rootCoverage = SpaceCoverage(tree: rootDeniedTree, target: folderTarget, usage: nil)
        #expect(rootCoverage.state == .permissionDenied)
        #expect(!rootCoverage.isComplete)
        #expect(rootCoverage.isRootPermissionDenied)
        #expect(rootCoverage.rootError == EPERM)
        #expect(rootCoverage.unreadableFolders == 1)
        #expect(rootCoverage.privacyDeniedFolders == 1)
        #expect(rootCoverage.measuredBytes == 0)
        #expect(!rootCoverage.hasVolumeAccounting)
        #expect(rootCoverage.totalBytes == nil)
        #expect(rootCoverage.availableBytes == nil)
        #expect(rootCoverage.outsideScopeBytes == nil)

        // Subfolder privacy denial keeps readable root size while flagging permissionDenied.
        var subStats = SpaceScanStats()
        subStats.files = 4
        subStats.directories = 3
        subStats.unreadable = 2
        subStats.privacyDenied = 1
        var rootRecord = SpaceStorage.Record()
        rootRecord.size = 120_000
        rootRecord.fileCount = 4
        rootRecord.incomplete = 2
        let storage = SpaceStorage(records: [rootRecord], arenas: [], rootName: "Home")
        let subTree = SpaceTree(rootURL: URL(fileURLWithPath: "/Users/me"), storage: storage, stats: subStats)
        let subCoverage = SpaceCoverage(
            tree: subTree,
            target: SpaceTarget(kind: .home, url: URL(fileURLWithPath: "/Users/me"), name: "Home"),
            usage: VolumeUsage(name: "Macintosh HD", total: 500_000_000, available: 200_000_000)
        )
        #expect(subCoverage.state == .permissionDenied)
        #expect(!subCoverage.isRootPermissionDenied)
        #expect(subCoverage.unreadableFolders == 2)
        #expect(subCoverage.privacyDeniedFolders == 1)
        #expect(subCoverage.measuredBytes == 120_000)
    }

    @Test func externalVolumeDisconnectMakesVolumeAccountingExplicitlyUnavailable() throws {
        let fx = try Fixture(); defer { fx.remove() }
        try fx.file("/Volumes/SSD/video.mov", bytes: 80_000)
        let volumeURL = fx.resolve("/Volumes/SSD")
        let tree = SpaceScanner.keepingAll.scan(volumeURL, name: "SSD")
        let target = SpaceTarget(kind: .volume, url: volumeURL, name: "SSD")
        let staleUsage = VolumeUsage(name: "SSD", total: 2_000_000_000, available: 500_000_000, plainAvailable: 450_000_000)

        let disconnected = SpaceCoverage(tree: tree, target: target, usage: staleUsage, isStale: true, isVolumeDisconnected: true)
        #expect(disconnected.state == .volumeDisconnected)
        #expect(disconnected.isVolumeDisconnected)
        #expect(!disconnected.isComplete)
        #expect(!disconnected.hasVolumeAccounting)
        #expect(disconnected.volumeName == nil)
        #expect(disconnected.totalBytes == nil)
        #expect(disconnected.availableBytes == nil)
        #expect(disconnected.plainFreeBytes == nil)
        #expect(disconnected.purgeableBytes == nil)
        #expect(disconnected.usedBytes == nil)
        #expect(disconnected.outsideScopeBytes == nil)
        #expect(disconnected.measuredBytes == tree.root.size)

        // When usage itself is nil, all volume fields stay nil rather than falling back to 0 B.
        let missingUsage = SpaceCoverage(tree: tree, target: target, usage: nil)
        #expect(!missingUsage.hasVolumeAccounting)
        #expect(missingUsage.totalBytes == nil)
        #expect(missingUsage.availableBytes == nil)
        #expect(missingUsage.outsideScopeBytes == nil)
    }

    @Test func staleAndStoppedScansAreSurfacedSeparatelyFromComplete() throws {
        let fx = try Fixture(); defer { fx.remove() }
        for folder in ["a", "b"] {
            try fx.file("/scan/\(folder)/file.bin", bytes: 40_000)
            try fx.file("/scan/\(folder)/sub/deep.bin", bytes: 40_000)
        }
        let progress = ScanProgress()
        var scanner = SpaceScanner.keepingAll
        scanner.threadCount = 1
        scanner.willReadFolder = { path in if path.hasSuffix("/scan/a") { progress.cancel() } }
        let stoppedTree = scanner.scan(fx.resolve("/scan"), progress: progress)
        let target = SpaceTarget(kind: .folder, url: fx.resolve("/scan"), name: "scan")

        let partial = SpaceCoverage(tree: stoppedTree, target: target, usage: nil)
        #expect(partial.wasStopped)
        #expect(partial.state == .partial)
        #expect(!partial.isComplete)

        let fullTree = SpaceScanner.keepingAll.scan(fx.resolve("/scan"))
        let stale = SpaceCoverage(tree: fullTree, target: target, usage: nil, isStale: true)
        #expect(!stale.wasStopped)
        #expect(stale.isStale)
        #expect(stale.state == .stale)
        #expect(!stale.isComplete)
    }

    @Test func iCloudPlaceholdersAndExclusionsAreReported() {
        var stats = SpaceScanStats()
        stats.files = 10
        stats.directories = 4
        stats.datalessSkipped = 7
        stats.hardLinkDuplicates = 3
        stats.otherVolumesSkipped = 2
        stats.excludedPaths = ["/System/Volumes/Data"]
        var rootRecord = SpaceStorage.Record()
        rootRecord.size = 500_000
        rootRecord.fileCount = 10
        rootRecord.cloudOnly = true
        let storage = SpaceStorage(records: [rootRecord], arenas: [], rootName: "Startup")
        let tree = SpaceTree(rootURL: URL(fileURLWithPath: "/"), storage: storage, stats: stats)
        let target = SpaceTarget(kind: .startupDisk, url: URL(fileURLWithPath: "/"), name: "Macintosh HD")

        let coverage = SpaceCoverage(tree: tree, target: target, usage: nil)
        #expect(coverage.state == .complete)
        #expect(coverage.isComplete)
        #expect(coverage.datalessSkipped == 7)
        #expect(coverage.hardLinkDuplicatesSkipped == 3)
        #expect(coverage.otherVolumesSkipped == 2)
        #expect(coverage.excludedPaths == ["/System/Volumes/Data"])
    }
}
