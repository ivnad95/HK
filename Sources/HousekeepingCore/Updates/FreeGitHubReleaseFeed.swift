import Foundation

/// The only public, manual-update channel for HouseKeeper Free. GitHub authenticates the
/// response over HTTPS. The asset digest describes the published bytes; it is not a Sparkle
/// signature or Apple notarisation. The app never downloads or installs the DMG.
public enum FreeGitHubReleaseFeed {
    public static let endpoint = URL(string: "https://api.github.com/repos/ivnad95/HK/releases?per_page=30")!
    private static let webBase = "https://github.com/ivnad95/HK/releases"
    private static let filename = "HouseKeeper-Free-universal-preview.dmg"
    static let responseLimit = 512 * 1024

    private struct Entry: Decodable {
        let name: String?
        let tag_name: String
        let target_commitish: String
        let prerelease: Bool
        let draft: Bool
        let published_at: String?
        let assets: [Asset]
    }

    private struct Asset: Decodable {
        let name: String
        let state: String
        let digest: String?
        let browser_download_url: String
        let size: Int
    }

    public static func parse(_ data: Data) throws(ReleaseFeedError) -> ReleaseInfo {
        guard data.count <= responseLimit else { throw .tooLarge }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else { throw .notJSON }
        let releases = entries.compactMap(release)
        guard let winner = releases.max(by: { $0.build < $1.build }),
              releases.filter({ $0.build == winner.build }).count == 1 else {
            throw .invalid("release", "doesn't identify a single verified HouseKeeper Free preview")
        }
        return winner.info
    }

    /// A cached or displayed Free preview may only open a canonical tag in the public repo.
    public static func permitsDetailsURL(_ url: URL) -> Bool {
        let prefix = webBase + "/tag/free-preview-"
        let address = url.absoluteString
        return address.hasPrefix(prefix) && matches(String(address.dropFirst(prefix.count)), #"\A[a-f0-9]{7}\z"#)
    }

    /// This channel's CFBundleVersion grows monotonically. Do not offer an older
    /// build just because its marketing version string sorts higher.
    public static func buildNumber(_ raw: String?) -> Int? {
        guard let raw, matches(raw, #"\A[1-9][0-9]{0,17}\z"#) else { return nil }
        return Int(raw)
    }

    public static func judge(_ latest: ReleaseInfo, installed: InstalledVersion, system: SystemVersion) -> ReleaseVerdict? {
        guard permitsDetailsURL(latest.downloadURL),
              let proposed = buildNumber(latest.build), let current = buildNumber(installed.build) else { return nil }
        guard proposed > current else { return .upToDate(latest: latest) }
        if let minimum = latest.minimumSystem, !system.satisfies(minimum) {
            return .needsNewerSystem(latest, required: minimum)
        }
        return .available(latest)
    }

    private static func matches(_ string: String, _ pattern: String) -> Bool {
        string.range(of: pattern, options: .regularExpression) != nil
    }

    private static func release(_ entry: Entry) -> (build: Int, info: ReleaseInfo)? {
        guard !entry.draft, entry.prerelease,
              matches(entry.target_commitish, #"\A[a-f0-9]{40}\z"#),
              entry.tag_name == "free-preview-" + String(entry.target_commitish.prefix(7)),
              let published = entry.published_at.flatMap(ReleaseFeed.date),
              let name = entry.name, let groups = name.wholeMatch(of: /HouseKeeper Free ([0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}) \(build ([1-9][0-9]{0,17})\) · Universal Preview/),
              let build = buildNumber(String(groups.output.2)),
              let detail = URL(string: webBase + "/tag/" + entry.tag_name) else { return nil }

        let assets = entry.assets.filter { $0.name == filename }
        guard assets.count == 1, let asset = assets.first, asset.state == "uploaded",
              asset.size > 0, let digest = asset.digest, matches(digest, #"\Asha256:[a-f0-9]{64}\z"#),
              asset.browser_download_url == webBase + "/download/" + entry.tag_name + "/" + filename else { return nil }
        let info = ReleaseInfo(version: String(groups.output.1), build: String(build), minimumSystem: "14.0", published: published,
                               notes: "Universal preview for Apple silicon and Intel. It is not notarised. See GitHub for release notes and the SHA-256 checksum.",
                               downloadURL: detail)
        return (build, info)
    }
}
