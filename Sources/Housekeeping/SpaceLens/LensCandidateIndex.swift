import Foundation
import HousekeepingCore

/// How the Storage Atlas map and its list are filtered. All files is the complete map; Cleanup
/// candidates shows only items found by the latest Reclaim (Smart Care) scan.
enum LensMapMode: String, CaseIterable, Identifiable {
    case allFiles, cleanupCandidates

    var id: String { rawValue }
    var title: String {
        switch self {
        case .allFiles: "All files"
        case .cleanupCandidates: "Cleanup candidates"
        }
    }
}

/// Read-only lookup of cleanup candidates from the latest Reclaim (Smart Care) scan, keyed by
/// normalised path. The Storage Atlas uses it only to filter the map and list; it never selects
/// anything and never changes what the map can move.
struct LensCandidateIndex: Equatable {
    let sortedPaths: [String]

    static let empty = LensCandidateIndex(paths: [])

    init(paths: [String]) {
        let normalized = paths.map { PathUtils.normalize($0) }.filter { !$0.isEmpty }
        sortedPaths = Array(Set(normalized)).sorted()
    }

    var isEmpty: Bool { sortedPaths.isEmpty }

    /// First index whose path is not less than `value`.
    private func lowerBound(_ value: String) -> Int {
        var low = 0
        var high = sortedPaths.count
        while low < high {
            let mid = (low + high) / 2
            if sortedPaths[mid] < value { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// True when `path` is a candidate or a candidate sits inside it (for a folder or a folded group).
    func contains(under path: String) -> Bool {
        let folder = PathUtils.normalize(path)
        guard !folder.isEmpty, !sortedPaths.isEmpty else { return false }
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        let index = lowerBound(folder)
        guard index < sortedPaths.count else { return false }
        let candidate = sortedPaths[index]
        return candidate == folder || candidate.hasPrefix(prefix)
    }
}
