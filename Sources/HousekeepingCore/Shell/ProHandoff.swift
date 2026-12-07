import Foundation

/// Moving from Free to Pro. Pro is a separate app that owns the licence: it stores the key in the Keychain,
/// activates it and manages billing. Free therefore never activates, stores or sends a key. It only checks that
/// what the user typed looks like a licence key, then asks macOS to open Pro's `housekeeper-pro://activate` link
/// (Pro fills the key in and the user still presses Unlock there), or points to the Pro download.
public enum ProHandoff {
    public static let scheme = "housekeeper-pro"
    public static let action = "activate"

    /// What to do with the key the user entered.
    public enum Plan: Equatable, Sendable {
        /// The text is not the shape the licence server issues. Nothing is opened.
        case invalidKey
        /// Pro is installed: open this link and Pro takes over.
        case openPro(URL)
        /// Pro is not installed, and a verified installer is available at this address.
        case download(URL)
        /// Pro is not installed and no installer is published yet.
        case unavailable
    }

    /// Trims whitespace and upper-cases, the way keys are issued.
    public static func normalised(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// The shape the licence server issues: `HK-PRO-PAID-` or `HK-PRO-GIFT-` and 40 upper-case hex digits.
    /// A shape check only. Whether the key is genuine is for Pro and the licence server to decide.
    public static func isLicenceKey(_ raw: String) -> Bool {
        let key = normalised(raw)
        let body: Substring
        if key.hasPrefix("HK-PRO-PAID-") { body = key.dropFirst(12) }
        else if key.hasPrefix("HK-PRO-GIFT-") { body = key.dropFirst(12) }
        else { return false }
        return body.count == 40 && body.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) }
    }

    /// `housekeeper-pro://activate?key=…`, or nil when the key is not a licence key.
    public static func activationURL(forKey raw: String) -> URL? {
        guard isLicenceKey(raw) else { return nil }
        return URL(string: "\(scheme)://\(action)?key=\(normalised(raw))")
    }

    /// The link macOS resolves to find out whether a Pro app is installed. It carries no key.
    public static var probeURL: URL { URL(string: "\(scheme)://\(action)")! }

    public static func plan(key raw: String, proInstalled: Bool, downloadURL: URL?) -> Plan {
        guard let link = activationURL(forKey: raw) else { return .invalidKey }
        if proInstalled { return .openPro(link) }
        if let downloadURL { return .download(downloadURL) }
        return .unavailable
    }
}
