import Foundation

/// Where the Free app's "Get HouseKeeper Pro" button goes, read from `HKProPurchaseURL`
/// (`Resources/Info.d/40-pro-link.plist`). Nil when the key is empty or not a plain https address,
/// so a build without it keeps the enquiry links only. The app opens the page in the browser and makes
/// no request itself, so Free still uses the network for update checks only.
public enum ProPurchaseLink {
    public static let infoKey = "HKProPurchaseURL"

    public static func from(infoDictionary info: [String: Any]?) -> URL? {
        guard let raw = (info?[infoKey] as? String)?.trimmingCharacters(in: .whitespaces), !raw.isEmpty,
              var parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil
        else { return nil }
        var query = (parts.queryItems ?? []).filter { $0.name != "src" && $0.name != "v" }
        query.append(URLQueryItem(name: "src", value: "free"))
        if let version = InstalledVersion.from(infoDictionary: info)?.version {
            query.append(URLQueryItem(name: "v", value: version))
        }
        parts.queryItems = query
        return parts.url
    }
}
