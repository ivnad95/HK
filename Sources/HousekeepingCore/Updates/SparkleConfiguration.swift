import Foundation

/// Sparkle stays off unless both its appcast and Ed25519 archive public key are present and valid.
public struct SparkleUpdateConfiguration: Equatable, Sendable {
    public let feedURL: URL
    public let publicKey: String

    public init?(info: [String: Any]?) {
        guard let address = info?["SUFeedURL"] as? String, let url = URL(string: address),
              ReleaseFeedFetcher.allowsRedirect(to: url),
              let key = (info?["SUPublicEDKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let data = Data(base64Encoded: key), data.count == 32 else { return nil }
        feedURL = url
        publicKey = key
    }

    public var host: String { feedURL.host ?? "the update server" }
}
