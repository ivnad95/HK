import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only Space Lens scans of the real Mac, for timing against the SPEC budget
/// (~1M files in ≤ 15 s warm). Opt-in: `HK_REAL_SCAN=1 swift test --filter SpaceLensRealMac`.
/// Never acts on anything.
@Suite("SpaceLensRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"), .serialized)
struct SpaceLensRealMacTests {
    @Test func homeScanTiming() {
        report("HOME", SpaceScanner().scan(Roots.system.home))
        // Second pass: warm caches.
        report("HOME (warm)", SpaceScanner().scan(Roots.system.home))
    }

    /// Home folders below ~1M files, the SPEC's budget size.
    @Test func millionFileBudget() {
        let home = Roots.system.home
        for folder in ["Library", "Developer", "Documents"] {
            report("~/\(folder)", SpaceScanner().scan(home.appendingPathComponent(folder)))
        }
    }

    @Test func startupDiskScanTiming() throws {
        guard ProcessInfo.processInfo.environment["HK_REAL_SCAN_ROOT"] == "1" else { return }
        let map = FirmlinkMap.system()
        var scanner = SpaceScanner()
        scanner.excludedPaths = Set(map.exclusions(forWalkFrom: "/"))
        scanner.privacyScope = PathUtils.realPath(Roots.system.home.path)
        let tree = scanner.scan(URL(fileURLWithPath: "/"))
        report("STARTUP DISK /", tree)
        print("  EPERM in home (Full Disk Access banner): \(tree.stats.privacyDeniedSamples.prefix(10))")
        if let usage = VolumeUsage.of(URL(fileURLWithPath: "/")) {
            print("  volume \(usage.name): used \(bytes(usage.used)) of \(bytes(usage.total))")
        }
    }

    private func report(_ label: String, _ tree: SpaceTree) {
        let stats = tree.stats
        print("""
        SPACE LENS \(label): \(String(format: "%.2f", stats.duration)) s, files \(stats.files), \
        dirs \(stats.directories), \(Int(stats.filesPerSecond)) files/s, size \(bytes(tree.root.size)), \
        nodes \(tree.nodeCount), unreadable \(stats.unreadable) (privacy \(stats.privacyDenied)), \
        dataless \(stats.datalessSkipped), hard-link dups \(stats.hardLinkDuplicates), \
        other volumes \(stats.otherVolumesSkipped), excluded \(stats.excludedPaths), rss \(bytes(residentBytes()))
        """)
        for child in tree.children(of: 0).prefix(8) {
            print("  \(child.name): \(bytes(child.size))")
        }
    }

    /// The sphere map on real folders: lays out the clouds of the 200 largest folders in ~/Library and
    /// the 100 with the most children (read-only scan) and times it; every cloud must keep its spheres
    /// apart at rest.
    @Test func sphereLayoutOnRealFolders() {
        let tree = SpaceScanner().scan(Roots.system.home.appendingPathComponent("Library"))
        let all = (0..<Int32(tree.nodeCount)).map { tree[$0] }.filter(\.isDirectory)
        let largest = all.sorted { $0.size > $1.size }.prefix(200)
        let busiest = all.map { ($0, tree.childIDs(of: $0.id).count) }.sorted { $0.1 > $1.1 }.prefix(100).map(\.0)
        var seen = Set<Int32>()
        let folders = (Array(largest) + busiest).filter { seen.insert($0.id).inserted }
        var timings: [Double] = []
        var spheres = 0
        var fullest = 0
        var overlaps = 0
        for folder in folders {
            let items = tree.children(of: folder.id).map { SphereLayout.Item(id: $0.id, size: $0.size) }
            let start = Date()
            let layout = SphereLayout.layout(SphereLayout.pick(items).items, aspect: 1.4)
            timings.append(Date().timeIntervalSince(start) * 1_000)
            spheres += layout.count
            fullest = max(fullest, layout.count)
            let discs = SpaceLensSphereTests.atRest(layout)
            for a in discs.indices {
                for b in discs.indices where b > a
                    && hypot(discs[a].center.x - discs[b].center.x, discs[a].center.y - discs[b].center.y) < discs[a].radius + discs[b].radius {
                    overlaps += 1
                }
            }
        }
        timings.sort()
        print("""
        SPHERE LAYOUT ~/Library: \(folders.count) folders, \(spheres) spheres (up to \(fullest) in one), median \
        \(String(format: "%.2f", timings.isEmpty ? 0 : timings[timings.count / 2])) ms, \
        worst \(String(format: "%.2f", timings.last ?? 0)) ms, overlaps at rest \(overlaps)
        """)
        #expect(overlaps == 0)
    }

    /// One scan per process, for a clean peak-memory reading:
    /// `HK_SPACE_TARGET=~/Library HK_SPACE_KEEP=16 HK_SPACE_MIN=0`.
    @Test func singleTarget() {
        let env = ProcessInfo.processInfo.environment
        guard let target = env["HK_SPACE_TARGET"] else { return }
        var scanner = SpaceScanner()
        if let keep = env["HK_SPACE_KEEP"].flatMap(Int.init) { scanner.filesKeptPerFolder = keep }
        if let minimum = env["HK_SPACE_MIN"].flatMap(Int64.init) { scanner.minimumKeptFileSize = minimum }
        let before = peakResidentBytes()
        let tree = scanner.scan(URL(fileURLWithPath: (target as NSString).expandingTildeInPath))
        report("\(target) keep \(scanner.filesKeptPerFolder) min \(scanner.minimumKeptFileSize)", tree)
        print("  peak rss before \(bytes(before)), after \(bytes(peakResidentBytes())), tree \(tree.nodeCount) nodes")
    }

    private func peakResidentBytes() -> Int64 {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Int64(usage.ru_maxrss) // bytes on macOS
    }

    private func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }

    private func residentBytes() -> Int64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int64(info.resident_size) : -1
    }
}
