import Foundation
import Observation

/// Where the Free app's "Get HouseKeeper Pro" button goes, read from `HKProPurchaseURL`
/// (`Resources/Info.d/40-pro-link.plist`). Only a plain https address on the reviewed site is
/// accepted, so a bad build value can never send someone to another host. Nil when the key is
/// missing or rejected, so the app shows an unavailable state and the support path instead.
///
/// Free opens the page only after an explicit click, in the user's browser, and makes no request
/// itself, so Free still uses the network for update checks only.
public enum ProPurchaseLink {
    public static let infoKey = "HKProPurchaseURL"

    /// The only host allowed to receive the explicit purchase and billing click from Free.
    public static let trustedHosts: Set<String> = ["housekeeper-mac.pages.dev"]

    public static func from(infoDictionary info: [String: Any]?) -> URL? {
        ProLinkSupport.taggedHTTPSLink(infoKey: infoKey, infoDictionary: info)
    }

    /// A validated https URL on the reviewed site at the site root, with no user, password or port.
    public static func isTrusted(_ url: URL) -> Bool {
        ProLinkSupport.isTrusted(url, requireRoot: true)
    }

    /// The destination handed to the system browser, or nil when the value is not trusted.
    public static func officialPurchaseURL(from url: URL?) -> URL? {
        guard let url, isTrusted(url) else { return nil }
        return url
    }

    /// `#pro-licence` on the reviewed site: view invoices, update payment details or cancel.
    public static func licenceManagementURL(from url: URL?) -> URL? {
        guard let url, isTrusted(url),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.fragment = "pro-licence"
        return parts.url
    }
}

/// Opens a purchase or management link at most once per deliberate click. Rapid repeat clicks are
/// ignored while an earlier click is inside the throttle window, so one action opens one browser tab.
/// If the system refuses the link, the failure stays visible with Retry and Copy official link.
@MainActor
@Observable
public final class ProPurchaseCoordinator {
    public enum Attempt: Equatable, Sendable {
        case idle
        case failed(URL)
        case unavailable
    }

    public private(set) var attempt: Attempt = .idle
    public private(set) var lastAttemptAt: Date?

    private let open: @MainActor (URL) -> Bool
    private let clock: @MainActor () -> Date
    private let throttle: TimeInterval
    private var lastAttempt: Date?

    public init(throttle: TimeInterval = 1.0,
                clock: @escaping @MainActor () -> Date = { Date() },
                open: @escaping @MainActor (URL) -> Bool) {
        self.throttle = max(0, throttle)
        self.clock = clock
        self.open = open
    }

    /// Returns true only when the browser accepted a trusted destination on this call.
    @discardableResult
    public func open(_ url: URL?, now: Date? = nil) -> Bool {
        let moment = now ?? clock()
        guard let trusted = ProPurchaseLink.officialPurchaseURL(from: url) else {
            attempt = .unavailable
            return false
        }
        if let lastAttempt, moment.timeIntervalSince(lastAttempt) < throttle {
            return false
        }
        lastAttempt = moment
        lastAttemptAt = moment
        if open(trusted) {
            attempt = .idle
            return true
        }
        attempt = .failed(trusted)
        return false
    }

    /// Retry after a failed open. A visible failure can be retried at once instead of being silently
    /// ignored by the click throttle; a successful retry clears the failure, so a second click is a no-op.
    @discardableResult
    public func retry(now: Date? = nil) -> Bool {
        guard case .failed(let url) = attempt else { return false }
        let moment = now ?? clock()
        lastAttempt = moment
        lastAttemptAt = moment
        if open(url) {
            attempt = .idle
            return true
        }
        attempt = .failed(url)
        return false
    }

    /// Text for "Copy official link"; nil when there is no trusted link to copy.
    public static func copyText(for url: URL?) -> String? {
        ProPurchaseLink.officialPurchaseURL(from: url)?.absoluteString
    }

    public func clearFailure() {
        if case .failed = attempt { attempt = .idle }
    }
}

enum ProLinkSupport {
    static func isTrusted(_ url: URL, requireRoot: Bool) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(),
              ProPurchaseLink.trustedHosts.contains(host),
              parts.user == nil, parts.password == nil, parts.port == nil
        else { return false }
        if requireRoot {
            return parts.path.isEmpty || parts.path == "/"
        }
        return true
    }

    static func taggedHTTPSLink(infoKey: String, infoDictionary info: [String: Any]?) -> URL? {
        guard let raw = (info?[infoKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, !raw.contains(where: \.isWhitespace),
              let rawURL = URL(string: raw),
              isTrusted(rawURL, requireRoot: infoKey == ProPurchaseLink.infoKey),
              var parts = URLComponents(url: rawURL, resolvingAgainstBaseURL: false)
        else { return nil }
        var query = (parts.queryItems ?? []).filter { $0.name != "src" && $0.name != "v" }
        query.append(URLQueryItem(name: "src", value: "free"))
        if let version = InstalledVersion.from(infoDictionary: info)?.version {
            query.append(URLQueryItem(name: "v", value: version))
        }
        parts.queryItems = query
        guard let result = parts.url, isTrusted(result, requireRoot: infoKey == ProPurchaseLink.infoKey) else {
            return nil
        }
        return result
    }
}

/// Where the Pro installer lives. It is empty until a signed, notarised and stapled installer has
/// been checked from a fresh download, so Free normally points to the link in the licence email.
public enum ProDownloadLink {
    public static let infoKey = "HKProDownloadURL"

    public static func from(infoDictionary info: [String: Any]?) -> URL? {
        guard let url = ProLinkSupport.taggedHTTPSLink(infoKey: infoKey, infoDictionary: info),
              ProLinkSupport.isTrusted(url, requireRoot: false) else { return nil }
        return url
    }
}
