import Foundation
import Testing
@testable import HousekeepingCore

@Suite("ProPurchaseLink")
struct ProPurchaseLinkTests {
    @Test func emptyOrMissingKeyHidesTheButton() {
        #expect(ProPurchaseLink.from(infoDictionary: nil) == nil)
        #expect(ProPurchaseLink.from(infoDictionary: [:]) == nil)
        #expect(ProPurchaseLink.from(infoDictionary: ["HKProPurchaseURL": "  "]) == nil)
    }

    @Test func onlyPlainHTTPSIsAccepted() {
        for bad in ["http://example.com/pro", "mailto:a@example.com", "file:///tmp/x", "https://user:pw@example.com/",
                    "javascript:alert(1)", "not a url", "https:///nohost"] {
            #expect(ProPurchaseLink.from(infoDictionary: ["HKProPurchaseURL": bad]) == nil, "\(bad)")
        }
    }

    @Test func tagsTheSourceAndVersion() throws {
        let url = try #require(ProPurchaseLink.from(infoDictionary: [
            "HKProPurchaseURL": "https://housekeeper-mac.pages.dev/?src=x#pro",
            "CFBundleShortVersionString": "0.3.1",
        ]))
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.host == "housekeeper-mac.pages.dev")
        #expect(parts.fragment == "pro")
        #expect(parts.queryItems == [URLQueryItem(name: "src", value: "free"), URLQueryItem(name: "v", value: "0.3.1")])
    }

    @Test func shippedFragmentOpensOfficialProPage() throws {
        let fragment = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Info.d/40-pro-link.plist")
        let plist = try #require(NSDictionary(contentsOf: fragment) as? [String: Any])
        let url = try #require(ProPurchaseLink.from(infoDictionary: plist))
        #expect(url.absoluteString == "https://housekeeper-mac.pages.dev/?src=free#pro")
        #expect(ProDownloadLink.from(infoDictionary: plist) == nil)
    }
}
