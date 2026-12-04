import Foundation

public enum ReleaseFetchError: Error, Equatable, Sendable, CustomStringConvertible {
    case notConfigured
    case refused(String)
    case insecureRedirect
    case http(Int)
    case tooLarge
    case timedOut
    case offline
    case network(String)

    public var description: String {
        switch self {
        case .notConfigured: "No update address is set for this build."
        case .refused(let reason): reason
        case .insecureRedirect: "The update server tried to switch to an untrusted address, so the check stopped."
        case .http(let status): "The update server answered with HTTP status \(status)."
        case .tooLarge: "The update feed is unexpectedly large."
        case .timedOut: "The update server didn't answer in time."
        case .offline: "This Mac appears to be offline."
        case .network(let message): message
        }
    }
}

/// Reads the update feed. HTTPS only (redirects to anything else are refused), short timeouts, a size cap,
/// and an ephemeral session without cookies, cache or credentials. Nothing about this Mac is sent: the
/// request is a plain GET with a generic User-Agent.
public struct ReleaseFeedFetcher: Sendable {
    public static let requestTimeout: TimeInterval = 10
    public static let resourceTimeout: TimeInterval = 15
    public static let userAgent = "Housekeeper update check"

    public let roots: Roots
    /// Tests only: adjusts the session configuration (e.g. a stub `URLProtocol`).
    let configure: (@Sendable (URLSessionConfiguration) -> Void)?

    public init(roots: Roots) {
        self.init(roots: roots, configure: nil)
    }

    init(roots: Roots, configure: (@Sendable (URLSessionConfiguration) -> Void)?) {
        self.roots = roots
        self.configure = configure
    }

    public func fetch(_ location: ReleaseFeedLocation) async throws(ReleaseFetchError) -> Data {
        switch location {
        case .notConfigured: throw .notConfigured
        case .invalid(let reason): throw .refused(reason)
        case .remote(let url): return try await download(url)
#if HOUSEKEEPER_DEV
        case .local(let url): return try readLocal(url)
#endif
        }
    }

    /// Only an `https` URL with a host may be followed.
    public static func allowsRedirect(to url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return false }
        return url.user == nil && url.password == nil
    }

    public static func makeConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        config.httpAdditionalHeaders = ["Accept": "application/json", "User-Agent": userAgent]
        return config
    }

    // MARK: Remote (HTTPS)

    private func download(_ url: URL) async throws(ReleaseFetchError) -> Data {
        guard Self.allowsRedirect(to: url) else { throw .refused("The update address must use HTTPS.") }
        let config = Self.makeConfiguration()
        configure?(config)
        let pinned = url == FreeGitHubReleaseFeed.endpoint
        let redirects = HTTPSOnlyRedirects(pinnedURL: pinned ? url : nil)
        let limit = pinned ? FreeGitHubReleaseFeed.responseLimit : ReleaseFeed.maxBytes
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                 timeoutInterval: Self.requestTimeout)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        do {
            // The redirect policy must be the task's delegate, as the async API documents. Set on the
            // session instead, the redirect callback was occasionally never delivered, and the task
            // sat until the resource timeout — an intermittent test failure and, rarely, a real
            // update check that took 15 seconds to give up.
            let (bytes, response) = try await session.bytes(for: request, delegate: redirects)
            // A refused redirect (to http or another scheme) arrives here as its 3xx answer.
            if redirects.didRefuse { throw ReleaseFetchError.insecureRedirect }
            guard let http = response as? HTTPURLResponse else { throw ReleaseFetchError.network("The update server's answer wasn't HTTP.") }
            guard Self.allowsRedirect(to: http.url ?? response.url), !pinned || http.url == url else { throw ReleaseFetchError.insecureRedirect }
            guard (200..<300).contains(http.statusCode) else { throw ReleaseFetchError.http(http.statusCode) }
            if http.expectedContentLength > Int64(limit) { throw ReleaseFetchError.tooLarge }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > limit { throw ReleaseFetchError.tooLarge }
            }
            return data
        } catch let error as ReleaseFetchError {
            throw error
        } catch {
            // However the refused redirect surfaced (3xx answer or a loading error), say what happened.
            if redirects.didRefuse { throw .insecureRedirect }
            if let error = error as? URLError { throw Self.map(error) }
            throw .network(error.localizedDescription)
        }
    }

    static func map(_ error: URLError) -> ReleaseFetchError {
        switch error.code {
        case .timedOut: .timedOut
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: .offline
        case .appTransportSecurityRequiresSecureConnection: .insecureRedirect
        case .cancelled: .network("The update check was cancelled.")
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .secureConnectionFailed, .clientCertificateRejected:
            .network("The secure connection to the update server failed.")
        case .cannotFindHost, .dnsLookupFailed: .network("The update server couldn't be found.")
        default: .network(error.localizedDescription)
        }
    }

#if HOUSEKEEPER_DEV
    // MARK: Local (development builds, fixtures only)

    private func readLocal(_ url: URL) throws(ReleaseFetchError) -> Data {
        // Checked again at read time: the file could have been swapped for a symlink since resolving.
        guard let inside = ReleaseFeedLocation.localFile(url, roots: roots) else {
            throw .refused("Local update feeds are only read in development, inside the fixture folder.")
        }
        guard let handle = FileHandle(forReadingAtPath: inside.path) else {
            throw .network("The local update feed can't be read.")
        }
        defer { try? handle.close() }
        do {
            let data = try handle.read(upToCount: ReleaseFeed.maxBytes + 1) ?? Data()
            guard data.count <= ReleaseFeed.maxBytes else { throw ReleaseFetchError.tooLarge }
            return data
        } catch let error as ReleaseFetchError {
            throw error
        } catch {
            throw .network("The local update feed can't be read: \(error.localizedDescription)")
        }
    }
#endif
}

/// Follows a redirect only when it stays on HTTPS; otherwise refuses it (the insecure address is never
/// requested) and remembers that it did, so the fetch reports a downgrade attempt. One per fetch.
final class HTTPSOnlyRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var refused = false
    private let pinnedURL: URL?

    init(pinnedURL: URL? = nil) { self.pinnedURL = pinnedURL }

    var didRefuse: Bool { lock.withLock { refused } }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard ReleaseFeedFetcher.allowsRedirect(to: request.url), pinnedURL == nil || request.url == pinnedURL else {
            lock.withLock { refused = true }
            return nil
        }
        return request
    }
}
