import Foundation
import Testing
@testable import HousekeepingCore

/// One real HTTPS request through the update fetcher (TLS, redirect delegate, timeouts), for timing and to see
/// the live path work. Opt-in: `HK_REAL_NETWORK=1 swift test --filter UpdatesRealNetwork`. It GETs IANA's
/// reserved example domain (not a feed, so parsing must refuse it) and sends nothing about this Mac.
@Suite("UpdatesRealNetwork", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_NETWORK"] == "1"))
struct UpdatesRealNetworkTests {
    @Test func liveHTTPSFetchIsRefusedAsAFeed() async throws {
        let fetcher = ReleaseFeedFetcher(roots: .system)
        let start = ContinuousClock.now
        let data = try await fetcher.fetch(.remote(URL(string: "https://example.com/")!))
        let elapsed = ContinuousClock.now - start
        print("UPDATES live HTTPS fetch: \(data.count) bytes in \(elapsed)")
        #expect(!data.isEmpty && data.count <= ReleaseFeed.maxBytes)
        #expect(throws: ReleaseFeedError.notJSON) { try ReleaseFeed.parse(data) }
        let result = await ReleaseChecker(fetcher: fetcher)
            .check(.remote(URL(string: "https://example.com/")!), installed: InstalledVersion(version: "0.1.0", build: "1"))
        #expect(result == .failed(ReleaseFeedError.notJSON.description))
    }

    @Test func unknownHostFailsQuicklyWithAReason() async {
        let start = ContinuousClock.now
        let result = await ReleaseChecker(fetcher: ReleaseFeedFetcher(roots: .system))
            .check(.remote(URL(string: "https://feed.invalid/housekeeper.json")!),
                   installed: InstalledVersion(version: "0.1.0", build: "1"))
        let elapsed = ContinuousClock.now - start
        print("UPDATES unknown host: \(result) in \(elapsed)")
        guard case .failed = result else {
            Issue.record("expected a failure, got \(result)")
            return
        }
        #expect(elapsed < .seconds(ReleaseFeedFetcher.resourceTimeout + 1))
    }
}
