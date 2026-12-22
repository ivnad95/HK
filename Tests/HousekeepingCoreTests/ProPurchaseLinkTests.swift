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

    @Test func onlyPlainHTTPSOnTheReviewedHostIsAccepted() {
        for bad in ["http://housekeeper-mac.pages.dev/#pro", "mailto:a@example.com", "file:///tmp/x",
                    "https://user:pw@housekeeper-mac.pages.dev/#pro", "javascript:alert(1)", "not a url",
                    "https:///nohost", "https://example.com/#pro", "https://housekeeper-mac.pages.dev.evil.com/#pro",
                    "https://housekeeper-mac.pages.dev:8443/#pro", "https://housekeeper-mac.pages.dev/other",
                    "https://housekeeper-mac.pages.dev/#pro extra"] {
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
        #expect(ProPurchaseLink.isTrusted(url))
    }

    @Test func billingUsesTheVerifiedLicenceRoute() throws {
        let purchase = try #require(ProPurchaseLink.from(infoDictionary: [
            "HKProPurchaseURL": "https://housekeeper-mac.pages.dev/#pro",
            "CFBundleShortVersionString": "0.3.1",
        ]))
        let billing = try #require(ProPurchaseLink.licenceManagementURL(from: purchase))
        let parts = try #require(URLComponents(url: billing, resolvingAgainstBaseURL: false))
        #expect(parts.scheme == "https")
        #expect(parts.host == "housekeeper-mac.pages.dev")
        #expect(parts.path == "/")
        #expect(parts.fragment == "pro-licence")
        #expect(ProPurchaseLink.licenceManagementURL(from: URL(string: "https://evil.example/#pro")) == nil)
        #expect(ProPurchaseLink.licenceManagementURL(from: nil) == nil)
    }

    @Test func shippedFragmentOpensOfficialProPage() throws {
        let fragment = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Info.d/40-pro-link.plist")
        let plist = try #require(NSDictionary(contentsOf: fragment) as? [String: Any])
        let url = try #require(ProPurchaseLink.from(infoDictionary: plist))
        #expect(url.absoluteString == "https://housekeeper-mac.pages.dev/?src=free#pro")
        #expect(ProDownloadLink.from(infoDictionary: plist) == nil)
    }

    @Test func downloadRequiresTheSameReviewedHost() throws {
        #expect(ProDownloadLink.from(infoDictionary: ["HKProDownloadURL": "https://example.com/Pro.dmg"]) == nil)
        #expect(ProDownloadLink.from(infoDictionary: ["HKProDownloadURL": "http://housekeeper-mac.pages.dev/Pro.dmg"]) == nil)
        let url = try #require(ProDownloadLink.from(infoDictionary: [
            "HKProDownloadURL": "https://housekeeper-mac.pages.dev/downloads/Pro.dmg",
        ]))
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.path == "/downloads/Pro.dmg")
    }

    @Test @MainActor func rapidClicksOpenOneBrowserTab() {
        var opened: [URL] = []
        let start = Date(timeIntervalSince1970: 1_000)
        let coordinator = ProPurchaseCoordinator(throttle: 1, clock: { start }, open: { opened.append($0); return true })
        let url = URL(string: "https://housekeeper-mac.pages.dev/?src=free#pro")!
        #expect(coordinator.open(url, now: start))
        #expect(coordinator.open(url, now: start.addingTimeInterval(0.2)) == false)
        #expect(coordinator.open(url, now: start.addingTimeInterval(0.9)) == false)
        #expect(opened.count == 1)
        #expect(coordinator.open(url, now: start.addingTimeInterval(1.1)))
        #expect(opened.count == 2)
    }

    @Test @MainActor func failureOffersRetryAndCopyWithoutLeavingFree() {
        var opened = 0
        var accept = false
        let start = Date(timeIntervalSince1970: 2_000)
        let coordinator = ProPurchaseCoordinator(throttle: 1, clock: { start }, open: { _ in
            opened += 1
            if accept { return true }
            return false
        })
        let url = URL(string: "https://housekeeper-mac.pages.dev/?src=free&v=0.3.1#pro")!
        #expect(coordinator.open(url, now: start) == false)
        #expect(coordinator.attempt == .failed(url))
        #expect(ProPurchaseCoordinator.copyText(for: url) == url.absoluteString)
        accept = true
        #expect(coordinator.retry(now: start.addingTimeInterval(0.1)))
        #expect(coordinator.attempt == .idle)
        #expect(opened == 2)
        #expect(coordinator.retry(now: start.addingTimeInterval(0.2)) == false)
        #expect(opened == 2)
        accept = false
        #expect(coordinator.open(url, now: start.addingTimeInterval(2)) == false)
        accept = true
        #expect(coordinator.retry(now: start.addingTimeInterval(2.05)))
        #expect(opened == 4)
    }

    @Test @MainActor func untrustedOrMissingLinksNeverReachTheOpener() {
        var opened = 0
        let coordinator = ProPurchaseCoordinator(open: { _ in opened += 1; return true })
        #expect(coordinator.open(nil) == false)
        #expect(coordinator.attempt == .unavailable)
        #expect(coordinator.open(URL(string: "https://evil.example/#pro")) == false)
        #expect(coordinator.open(URL(string: "http://housekeeper-mac.pages.dev/#pro")) == false)
        #expect(opened == 0)
        #expect(ProPurchaseCoordinator.copyText(for: URL(string: "https://evil.example/#pro")) == nil)
    }

    @Test @MainActor func licenseManagementClickUsesItsOwnTrustedDestination() {
        var opened: [URL] = []
        let coordinator = ProPurchaseCoordinator(open: { opened.append($0); return true })
        let purchase = URL(string: "https://housekeeper-mac.pages.dev/?src=free&v=0.3.1#pro")!
        let billing = ProPurchaseLink.licenceManagementURL(from: purchase)
        #expect(coordinator.open(billing))
        #expect(opened.first?.fragment == "pro-licence")
        #expect(opened.first?.host == "housekeeper-mac.pages.dev")
    }
}
