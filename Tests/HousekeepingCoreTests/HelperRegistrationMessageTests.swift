import Foundation
import Testing
@testable import HousekeepingCore

struct HelperRegistrationMessageTests {
    @Test func explainsTheWrappedResourceSignatureError() {
        let underlying = NSError(domain: NSOSStatusErrorDomain, code: -67056)
        let wrapped = NSError(domain: "SMAppServiceErrorDomain", code: 1, userInfo: [NSUnderlyingErrorKey: underlying])
        let message = HelperRegistrationMessage.text(for: wrapped)
        #expect(message.contains("-67056"))
        #expect(message.contains("without the helper"))
        #expect(message.contains("Full Disk Access does not fix code signing"))
    }

    @Test func recognisesTheObservedMessageWithoutMisreadingOtherErrors() {
        let observed = NSError(domain: "SMAppServiceErrorDomain", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Codesigning failure loading plist: app.housekeeping.helper.plist code: -67056",
        ])
        #expect(HelperRegistrationMessage.text(for: observed).contains("without the helper"))

        let different = NSError(domain: "SMAppServiceErrorDomain", code: -67056, userInfo: [
            NSLocalizedDescriptionKey: "A different service failure",
        ])
        #expect(HelperRegistrationMessage.text(for: different) == "A different service failure")
    }
}
