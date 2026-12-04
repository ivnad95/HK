import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Public HouseKeeper Free releases")
struct FreeGitHubReleaseFeedTests {
    private let commit = "8666af4be199425f3a3dd70d45def19df4c25ff3"
    private let digest = "a4335fd686f0951dbcf325a2ed81e753c85921238434c4b4408893347a7fa01b"
    private let base = "https://github.com/ivnad95/HK/releases"
    private let file = "HouseKeeper-Free-universal-preview.dmg"

    @Test func parsesPublishedBuild46() throws {
        let item = try FreeGitHubReleaseFeed.parse(data([entry()]))
        #expect(item.version == "0.1.0")
        #expect(item.build == "46")
        #expect(item.downloadURL.absoluteString == "\(base)/tag/free-preview-8666af4")
        #expect(item.notes.contains("not notarised"))
        #expect(!item.notes.contains("UNTRUSTED"))
        #expect(FreeGitHubReleaseFeed.permitsDetailsURL(item.downloadURL))
    }

    @Test func findsHighestBuildNotTheFirstOrHighestMarketingVersion() throws {
        let item = try FreeGitHubReleaseFeed.parse(data([
            entry(name: "HouseKeeper Free 99.0.0 (build 45) · Universal Preview", target: String(repeating: "a", count: 40)),
            entry(),
            entry(name: "HouseKeeper Free 0.1.0 (build 82) · Universal Preview", target: String(repeating: "c", count: 40))
        ]))
        #expect(item.build == "82")
    }

    @Test func rejectsDraftProUnpublishedOrMismatchedAssets() throws {
        let inputs = [
            entry(draft: true),
            entry(prerelease: false),
            entry(name: "HouseKeeper Pro 0.1.0 (build 46) · Universal Preview"),
            entry(name: "HouseKeeper Free 0.1.0 (build 46) · Universal Preview\n"),
            entry(target: "main"),
            entry(tag: "free-preview-abcdef0"),
            entry(file: "HouseKeeper-Pro.dmg"),
            entry(assetURL: URL(string: "https://example.org/preview.dmg")!),
            entry(digest: "sha256:bad"),
            entry(state: "new"),
            entry(size: 0),
            entry(date: "not-a-date"),
            entry(name: "HouseKeeper Free 0.1.0 (build 0) · Universal Preview"),
            entry(name: "HouseKeeper Free 0.1.0 (build 99999999999999999999) · Universal Preview")
        ]
        for value in inputs {
            #expect(throws: ReleaseFeedError.self) { try FreeGitHubReleaseFeed.parse(data([value])) }
        }
        #expect(throws: ReleaseFeedError.self) {
            try FreeGitHubReleaseFeed.parse(data([entry(), entry(target: String(repeating: "a", count: 40))]))
        }
    }

    @Test func comparesNumericBuildAcrossMarketingVersionChanges() throws {
        let item = try FreeGitHubReleaseFeed.parse(data([entry()]))
        let newer = FreeGitHubReleaseFeed.judge(item, installed: InstalledVersion(version: "9.0.0", build: "45"), system: .init(14))
        #expect(newer == .available(item))
        #expect(FreeGitHubReleaseFeed.judge(item, installed: .init(version: "0.0.1", build: "46"), system: .init(14)) == .upToDate(latest: item))
        #expect(FreeGitHubReleaseFeed.judge(item, installed: .init(version: "0.1.0", build: "47"), system: .init(14)) == .upToDate(latest: item))
        #expect(FreeGitHubReleaseFeed.judge(item, installed: .init(version: "0.1.0", build: "45"), system: .init(13)) == .needsNewerSystem(item, required: "14.0"))
        #expect(FreeGitHubReleaseFeed.judge(item, installed: .init(version: "0.1.0", build: nil), system: .init(14)) == nil)
    }

    @Test func onlyOpensCanonicalFreeRepositoryReleasePages() {
        let urls = [
            "https://example.org/ivnad95/HK/releases/tag/free-preview-8666af4",
            "https://github.com/other/HK/releases/tag/free-preview-8666af4",
            "https://github.com/ivnad95/housekeeper/releases/tag/free-preview-8666af4",
            "\(base)/download/free-preview-8666af4/\(file)",
            "\(base)/tag/free-preview-8666af4?redirect=evil",
            "\(base)/tag/free-preview-8666af4#x",
            "\(base)/tag/free-preview-a8666af4"
        ]
        for text in urls { #expect(!FreeGitHubReleaseFeed.permitsDetailsURL(URL(string: text)!)) }
    }

    private func data(_ entries: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: entries)
    }

    private func entry(name: String = "HouseKeeper Free 0.1.0 (build 46) · Universal Preview",
                       target: String? = nil, tag customTag: String? = nil, prerelease: Bool = true, draft: Bool = false,
                       file customFile: String? = nil, assetURL: URL? = nil, digest customDigest: String? = nil,
                       state: String = "uploaded", size: Int = 21926912,
                       date: String = "2026-12-04T07:36:01Z") -> [String: Any] {
        let sha = target ?? commit
        let tag = customTag ?? "free-preview-" + String(sha.prefix(7))
        let asset = customFile ?? file
        return [
            "name": name, "tag_name": tag, "target_commitish": sha, "prerelease": prerelease, "draft": draft,
            "published_at": date, "body": "UNTRUSTED https://example.org",
            "assets": [["name": asset, "digest": customDigest ?? "sha256:" + digest, "state": state, "size": size,
                        "browser_download_url": assetURL?.absoluteString ?? "\(base)/download/\(tag)/\(asset)"]]
        ]
    }
}
