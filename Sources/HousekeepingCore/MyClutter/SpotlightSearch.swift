import CoreServices
import Foundation

struct SpotlightHit: Sendable, Equatable {
    let path: String
    let size: Int64
    let lastUsed: Date?
}

enum SpotlightOutcome: Sendable {
    case hits([SpotlightHit])
    case unavailable(String)
}

/// Spotlight lookups for Large & Old. Read-only; runs a synchronous `MDQuery` on the calling thread.
enum SpotlightSearch {
    /// Items of at least `minimumSize` bytes (`kMDItemFSSize`) below `folder`, with `kMDItemLastUsedDate`.
    static func largeItems(in folder: String, minimumSize: Int64) -> SpotlightOutcome {
        let text = "kMDItemFSSize >= \(max(1, minimumSize))"
        let attributes = [kMDItemPath, kMDItemFSSize, kMDItemLastUsedDate] as CFArray
        guard let query = MDQueryCreate(kCFAllocatorDefault, text as CFString, attributes, nil) else {
            return .unavailable("Spotlight couldn't create the query.")
        }
        MDQuerySetSearchScope(query, [folder] as CFArray, 0)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else {
            return .unavailable("Spotlight didn't run the query.")
        }
        MDQueryDisableUpdates(query)
        var hits: [SpotlightHit] = []
        let count = MDQueryGetResultCount(query)
        hits.reserveCapacity(count)
        for index in 0..<count {
            // Read from the item itself: the value-list shortcut returns nil for kMDItemPath.
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { continue }
            let size = (MDItemCopyAttribute(item, kMDItemFSSize) as? NSNumber)?.int64Value ?? 0
            hits.append(SpotlightHit(path: path, size: size, lastUsed: MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date))
        }
        MDQueryStop(query)
        return .hits(hits)
    }

}
