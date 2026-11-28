import Foundation
import Testing
@testable import HousekeepingCore

/// Serves canned answers for `https://<unique host>/…` so the real URLSession path (redirect delegate,
/// status handling, size cap) runs offline. Each test uses its own host, so parallel tests don't interfere.
final class StubFeedProtocol: URLProtocol, @unchecked Sendable {
    enum Reply: Sendable {
        case ok(Data, headers: [String: String] = [:])
        case status(Int)
        case redirect(to: String)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies: [String: Reply] = [:]
    nonisolated(unsafe) private static var requests: [String: [URLRequest]] = [:]

    static func serve(_ url: String, _ reply: Reply) { lock.withLock { replies[url] = reply } }
    static func requests(for host: String) -> [URLRequest] { lock.withLock { requests[host] ?? [] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// Answers on the loading thread, inside `startLoading`; the stub has nothing to wait for, so no
    /// queue sits between the answer and the task that asked for it.
    override func startLoading() {
        guard let url = request.url else { return }
        let reply = Self.lock.withLock { () -> Reply? in
            Self.requests[url.host ?? "", default: []].append(request)
            return Self.replies[url.absoluteString]
        }
        switch reply {
        case .ok(let data, let headers)?:
            respond(200, headers: headers, body: data)
        case .status(let code)?:
            respond(code, headers: [:], body: Data())
        case .redirect(let target)?:
            let destination = URL(string: target)!
            if ReleaseFeedFetcher.allowsRedirect(to: destination) {
                let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                               headerFields: ["Location": target])!
                // The loader owns the redirect from here: it stops this protocol and starts the new
                // request, so the load is not finished here as well.
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: destination),
                                    redirectResponse: response)
            } else {
                // A redirect the fetcher must refuse: deliver it as its 3xx answer, whose URL is the
                // insecure target, so `download` reports it without ever requesting it. Handing it
                // to the loader instead leaves the task waiting for the resource timeout when the
                // task delegate returns nil.
                respond(302, headers: ["Location": target], body: Data(), url: destination)
            }
        case nil:
            respond(404, headers: [:], body: Data())
        }
    }

    override func stopLoading() {}

    private func respond(_ code: Int, headers: [String: String], body: Data, url: URL? = nil) {
        let response = HTTPURLResponse(url: url ?? request.url!, statusCode: code, httpVersion: "HTTP/1.1",
                                       headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("UpdatesFetch")
struct UpdatesFetchTests {
    let host = "feed-\(UUID().uuidString.lowercased()).test"
    let fetcher = ReleaseFeedFetcher(roots: .system) {
        $0.protocolClasses = [StubFeedProtocol.self]
        // The stub answers inside `startLoading`; this budget is only a failsafe so a loaded runner's
        // scheduling delay cannot be reported as `.timedOut`. Production keeps its 10s/15s budgets,
        // pinned by `sessionIsShortLivedAndKeepsNothing`.
        $0.timeoutIntervalForRequest = 120
        $0.timeoutIntervalForResource = 120
    }
    static let feed = Data(#"{"version": "9.9", "downloadURL": "https://example.org/hk.dmg"}"#.utf8)

    func url(_ path: String) -> URL { URL(string: "https://\(host)\(path)")! }

    func fetch(_ path: String) async -> Result<Data, ReleaseFetchError> {
        do { return .success(try await fetcher.fetch(.remote(url(path)))) } catch { return .failure(error) }
    }

    @Test func fetchesOverHTTPS() async throws {
        StubFeedProtocol.serve(url("/feed.json").absoluteString, .ok(Self.feed))
        let data = try await fetch("/feed.json").get()
        #expect(data == Self.feed)
        let request = try #require(StubFeedProtocol.requests(for: host).first)
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == ReleaseFeedFetcher.userAgent)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(request.httpBody == nil)
    }

    @Test func refusesADowngradeToHTTP() async {
        StubFeedProtocol.serve(url("/feed.json").absoluteString, .redirect(to: "http://\(host)/feed.json"))
        StubFeedProtocol.serve("http://\(host)/feed.json", .ok(Self.feed))
        let result = await fetch("/feed.json")
        #expect(result == .failure(.insecureRedirect), "got \(result)")
        #expect(StubFeedProtocol.requests(for: host).allSatisfy { $0.url?.scheme == "https" })
    }

    @Test func followsRedirectsThatStayOnHTTPS() async throws {
        StubFeedProtocol.serve(url("/old.json").absoluteString, .redirect(to: url("/new.json").absoluteString))
        StubFeedProtocol.serve(url("/new.json").absoluteString, .ok(Self.feed))
        #expect(try await fetch("/old.json").get() == Self.feed)
    }

    @Test func reportsHTTPErrors() async {
        StubFeedProtocol.serve(url("/gone.json").absoluteString, .status(410))
        #expect(await fetch("/gone.json") == .failure(.http(410)))
        StubFeedProtocol.serve(url("/same.json").absoluteString, .status(304))
        #expect(await fetch("/same.json") == .failure(.http(304)))
        #expect(await fetch("/never-served.json") == .failure(.http(404)))
    }

    @Test func stopsAtTheSizeCap() async {
        let big = Data(repeating: 0x20, count: ReleaseFeed.maxBytes + 10)
        StubFeedProtocol.serve(url("/big.json").absoluteString, .ok(big))
        #expect(await fetch("/big.json") == .failure(.tooLarge))
        StubFeedProtocol.serve(url("/announced.json").absoluteString,
                               .ok(Self.feed, headers: ["Content-Length": "\(ReleaseFeed.maxBytes * 4)"]))
        #expect(await fetch("/announced.json") == .failure(.tooLarge))
    }

    @Test func refusesPlainHTTPAndUnconfiguredFeeds() async {
        await #expect(throws: ReleaseFetchError.refused("The update address must use HTTPS.")) {
            try await fetcher.fetch(.remote(URL(string: "http://\(host)/feed.json")!))
        }
        await #expect(throws: ReleaseFetchError.notConfigured) { try await fetcher.fetch(.notConfigured) }
        await #expect(throws: ReleaseFetchError.refused("nope")) { try await fetcher.fetch(.invalid("nope")) }
        #expect(StubFeedProtocol.requests(for: host).isEmpty)
    }

    @Test func sessionIsShortLivedAndKeepsNothing() {
        let config = ReleaseFeedFetcher.makeConfiguration()
        #expect(config.timeoutIntervalForRequest <= 10)
        #expect(config.timeoutIntervalForResource <= 15)
        #expect(config.httpCookieStorage == nil && !config.httpShouldSetCookies)
        #expect(config.urlCache == nil && config.urlCredentialStorage == nil)
        #expect(!config.waitsForConnectivity)
        #expect(config.tlsMinimumSupportedProtocolVersion == .TLSv12)
    }

    @Test(arguments: [
        ("https://example.org/feed.json", true), ("HTTPS://example.org/a", true), ("http://example.org/feed.json", false),
        ("ftp://example.org/feed.json", false), ("https://u:p@example.org/a", false), ("file:///tmp/feed.json", false),
    ])
    func redirectPolicy(_ link: String, _ allowed: Bool) {
        #expect(ReleaseFeedFetcher.allowsRedirect(to: URL(string: link)) == allowed)
    }

    @Test func networkErrorsAreExplained() {
        #expect(ReleaseFeedFetcher.map(URLError(.timedOut)) == .timedOut)
        #expect(ReleaseFeedFetcher.map(URLError(.notConnectedToInternet)) == .offline)
        #expect(ReleaseFeedFetcher.map(URLError(.appTransportSecurityRequiresSecureConnection)) == .insecureRedirect)
        #expect(ReleaseFeedFetcher.map(URLError(.serverCertificateUntrusted))
            == .network("The secure connection to the update server failed."))
    }
}

@Suite("UpdatesLocalFeed")
struct UpdatesLocalFeedTests {
    @Test func readsAFeedInsideTheFixture() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let feed = try fixture.file("/feeds/feed.json", contents: UpdatesFetchTests.feed)
        let data = try await ReleaseFeedFetcher(roots: fixture.roots).fetch(.local(feed))
        #expect(data == UpdatesFetchTests.feed)
    }

    @Test func refusesLocalFeedsWithoutHKRoot() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let feed = try fixture.file("/feeds/feed.json", contents: UpdatesFetchTests.feed)
        await #expect(throws: ReleaseFetchError.self) { try await ReleaseFeedFetcher(roots: .system).fetch(.local(feed)) }
    }

    @Test func rechecksAtReadTimeWhenTheFileBecameASymlink() async throws {
        let fixture = try Fixture()
        let outside = try Fixture()
        defer { fixture.remove(); outside.remove() }
        let feed = try fixture.file("/feeds/feed.json", contents: UpdatesFetchTests.feed)
        let location = ReleaseFeedLocation.validate(feed.absoluteString, roots: fixture.roots)
        #expect(location == .local(feed))
        // Swap the checked file for a link that leaves the fixture.
        let secret = try outside.file("/secret.json", contents: UpdatesFetchTests.feed)
        try FileManager.default.removeItem(at: feed)
        try fixture.symlink("/feeds/feed.json", to: secret.path)
        await #expect(throws: ReleaseFetchError.refused("Local update feeds are only read in development, inside the fixture folder.")) {
            try await ReleaseFeedFetcher(roots: fixture.roots).fetch(location)
        }
    }

    @Test func permissionDeniedIsAnErrorNotACrash() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let feed = try fixture.file("/feeds/feed.json", contents: UpdatesFetchTests.feed)
        fixture.lock(feed)
        await #expect(throws: ReleaseFetchError.network("The local update feed can't be read.")) {
            try await ReleaseFeedFetcher(roots: fixture.roots).fetch(.local(feed))
        }
    }

    @Test func missingAndOversizedLocalFeeds() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.dir("/feeds")
        let missing = fixture.resolve("/feeds/none.json")
        await #expect(throws: ReleaseFetchError.self) { try await ReleaseFeedFetcher(roots: fixture.roots).fetch(.local(missing)) }
        let big = try fixture.file("/feeds/big.json", bytes: ReleaseFeed.maxBytes + 1)
        await #expect(throws: ReleaseFetchError.tooLarge) { try await ReleaseFeedFetcher(roots: fixture.roots).fetch(.local(big)) }
    }
}
