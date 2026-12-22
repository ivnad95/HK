import Foundation
import Testing
@testable import HousekeepingCore

@Suite("ProHandoff")
struct ProHandoffTests {
    private let hex = String(repeating: "AB12CD34EF", count: 4)
    private var paid: String { "HK-PRO-PAID-" + hex }
    private var gift: String { "HK-PRO-GIFT-" + hex }

    @Test func acceptsTheShapeTheServerIssues() {
        #expect(ProHandoff.isLicenceKey(paid))
        #expect(ProHandoff.isLicenceKey(gift))
        #expect(ProHandoff.isLicenceKey("  \(paid.lowercased())\n"))
    }

    @Test func rejectsEverythingElse() {
        let bad = ["", "HK-PRO-PAID-", "HK-PRO-TEST-001", "HK-PRO-PAID-" + String(repeating: "A", count: 39),
                   "HK-PRO-PAID-" + String(repeating: "A", count: 41), "HK-PRO-PAID-" + String(repeating: "G", count: 40),
                   "HK-FREE-PAID-" + hex, "https://example.com/" + hex]
        for key in bad { #expect(!ProHandoff.isLicenceKey(key), "\(key)") }
    }

    @Test func activationLinkCarriesOnlyTheNormalisedKey() throws {
        let url = try #require(ProHandoff.activationURL(forKey: " \(paid.lowercased()) "))
        #expect(url.absoluteString == "housekeeper-pro://activate?key=\(paid)")
        #expect(ProHandoff.activationURL(forKey: "nonsense") == nil)
    }

    @Test func probeLinkCarriesNoKey() {
        #expect(ProHandoff.probeURL.absoluteString == "housekeeper-pro://activate")
    }

    @Test func plansFollowWhatIsInstalledAndPublished() throws {
        let download = try #require(URL(string: "https://example.com/pro"))
        #expect(ProHandoff.plan(key: "nope", recipient: .trusted, downloadURL: download) == .invalidKey)
        #expect(ProHandoff.plan(key: paid, recipient: .trusted, downloadURL: nil)
                == .openPro(try #require(ProHandoff.activationURL(forKey: paid))))
        #expect(ProHandoff.plan(key: paid, recipient: .untrusted, downloadURL: download) == .untrustedRecipient)
        #expect(ProHandoff.plan(key: paid, recipient: .none, downloadURL: download) == .download(download))
        #expect(ProHandoff.plan(key: paid, recipient: .none, downloadURL: nil) == .unavailable)
    }

    @Test func keyGoesOnlyToTheSameDeveloperIDTeam() {
        let pro = URL(fileURLWithPath: "/Applications/HouseKeeper Pro.app")
        let free = URL(fileURLWithPath: "/Applications/Housekeeper.app")
        let team = SigningIdentity(identifier: "app.housekeeping.mac", teamID: "ABCDE12345", cdhash: nil, isAdHoc: false)
        let other = SigningIdentity(identifier: "app.housekeeping.mac", teamID: "ZZZZZ99999", cdhash: nil, isAdHoc: false)
        let adHoc = SigningIdentity(identifier: "app.housekeeping.mac", teamID: nil, cdhash: Data(count: 20), isAdHoc: true)
        func recipient(_ handler: SigningIdentity?, _ url: URL?, own: SigningIdentity?) -> ProHandoff.Recipient {
            ProHandoff.recipient(handler: handler, handlerURL: url, own: own, ownURL: free)
        }
        #expect(recipient(nil, nil, own: team) == .none)
        #expect(recipient(team, pro, own: team) == .trusted)
        #expect(recipient(other, pro, own: team) == .untrusted)
        #expect(recipient(adHoc, pro, own: team) == .untrusted)
        #expect(recipient(nil, pro, own: team) == .untrusted)
        #expect(recipient(team, pro, own: adHoc) == .untrusted)
        #expect(recipient(team, pro, own: nil) == .untrusted)
        #expect(recipient(team, free, own: team) == .untrusted)
    }
}

@Suite("ProDownloadLink")
struct ProDownloadLinkTests {
    @Test func emptyOrMissingKeyMeansNoDownload() {
        #expect(ProDownloadLink.from(infoDictionary: nil) == nil)
        #expect(ProDownloadLink.from(infoDictionary: ["HKProDownloadURL": ""]) == nil)
        // The purchase key is not the download key.
        #expect(ProDownloadLink.from(infoDictionary: ["HKProPurchaseURL": "https://example.com/"]) == nil)
    }

    @Test func onlyPlainHTTPSOnTheReviewedHostIsAccepted() {
        for bad in ["http://housekeeper-mac.pages.dev/Pro.dmg", "file:///tmp/Pro.dmg", "https://user:pw@example.com/",
                    "https://example.com/pro", "https://housekeeper-mac.pages.dev:8443/Pro.dmg", "not a url"] {
            #expect(ProDownloadLink.from(infoDictionary: ["HKProDownloadURL": bad]) == nil, "\(bad)")
        }
    }

    @Test func tagsTheSourceAndVersion() throws {
        let url = try #require(ProDownloadLink.from(infoDictionary: [
            "HKProDownloadURL": "https://housekeeper-mac.pages.dev/pro", "CFBundleShortVersionString": "0.3.1",
        ]))
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.queryItems == [URLQueryItem(name: "src", value: "free"), URLQueryItem(name: "v", value: "0.3.1")])
    }

    @Test func shippedFragmentLeavesTheDownloadOff() throws {
        let fragment = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Info.d/40-pro-link.plist")
        let plist = try #require(NSDictionary(contentsOf: fragment) as? [String: Any])
        #expect(plist["HKProDownloadURL"] as? String == "")
        #expect(ProDownloadLink.from(infoDictionary: plist) == nil)
    }
}
