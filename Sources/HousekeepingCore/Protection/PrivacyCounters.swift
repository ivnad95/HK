import Foundation

/// Read-only item counts for the privacy rows. nil = unknown (never "0").
enum PrivacyCounters {
    /// `Cookies.binarycookies`: "cook", page count and sizes (big-endian), then pages whose
    /// second little-endian UInt32 is the page's cookie count.
    static func binaryCookies(_ url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url), data.count >= 8,
              data.prefix(4) == Data("cook".utf8) else { return nil }
        let bytes = [UInt8](data)
        func bigEndian(_ offset: Int) -> Int? {
            guard offset + 4 <= bytes.count else { return nil }
            return bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
        }
        func littleEndian(_ offset: Int) -> Int? {
            guard offset + 4 <= bytes.count else { return nil }
            return bytes[offset..<offset + 4].reversed().reduce(0) { $0 << 8 | Int($1) }
        }
        guard let pages = bigEndian(4), pages < 100_000 else { return nil }
        var offset = 8 + pages * 4
        var total = 0
        for page in 0..<pages {
            guard let size = bigEndian(8 + page * 4), let count = littleEndian(offset + 4) else { return nil }
            total += count
            offset += size
        }
        return total
    }

    /// Count of an array under `key` in a property list file.
    static func plistArray(_ url: URL, key: String) -> Int? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return (plist[key] as? [Any])?.count ?? 0
    }

    /// Safari's `LastSession.plist`: tabs across all saved windows.
    static func safariSessionTabs(_ url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let windows = plist["SessionWindows"] as? [[String: Any]] ?? []
        return windows.reduce(0) { $0 + (($1["TabStates"] as? [Any])?.count ?? 0) }
    }

    /// Firefox `logins.json` → number of saved logins.
    static func firefoxLogins(_ url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (json["logins"] as? [Any])?.count ?? 0
    }

    /// `.sfl2/.sfl3/.sfl4` recent-items lists: keyed archives whose root holds an `items` array.
    /// Decoded with a fixed set of plain Foundation classes (secure coding).
    static func sharedFileList(_ url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let classes: [AnyClass] = [NSDictionary.self, NSArray.self, NSString.self, NSData.self, NSNumber.self,
                                   NSUUID.self, NSDate.self, NSURL.self]
        guard let root = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: data) as? NSDictionary,
              let items = root["items"] as? NSArray else { return nil }
        return items.count
    }

    /// Direct children of folders (e.g. one entry per website).
    static func children(_ folders: [URL]) -> Int {
        folders.reduce(0) { sum, folder in
            guard case .success(let entries) = DirectoryListing.list(folder) else { return sum }
            return sum + entries.filter { $0.name != ".DS_Store" }.count
        }
    }

    static func phrase(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(count.formatted()) \(count == 1 ? singular : plural ?? singular + "s")"
    }
}
