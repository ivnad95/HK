import Foundation
import Testing
@testable import HousekeepingCore

@Suite("TrashWording")
struct TrashWordingTests {
    @Test("British-style English says Bin, like Finder")
    func bin() {
        for language in ["en-GB", "en-AU", "en-NZ", "en-IE", "en-IN", "en_GB", "en-Latn-GB"] {
            #expect(TrashWording.noun(forPreferredLanguages: [language, "en-US"]) == "Bin", "\(language)")
        }
    }

    @Test("US and Canadian English, other languages and no preference say Trash")
    func trash() {
        for languages in [["en-US"], ["en-CA"], ["en"], ["fr-FR", "en-GB"], ["de-GB"], []] {
            #expect(TrashWording.noun(forPreferredLanguages: languages) == "Trash", "\(languages)")
        }
    }

    @Test("Only the first preference counts")
    func firstOnly() {
        #expect(TrashWording.noun(forPreferredLanguages: ["en-US", "en-GB"]) == "Trash")
    }

    @Test("Stored History actions read in this Mac's word, and stay as stored")
    func adapt() {
        #expect(TrashWording.adapt("Moved to Trash", to: "Bin") == "Moved to Bin")
        #expect(TrashWording.adapt("Put back from Trash", to: "Bin") == "Put back from Bin")
        #expect(TrashWording.adapt("Moved to Trash", to: "Trash") == "Moved to Trash")
        let entry = HistoryEntry(module: .cleanup, action: "Moved to Trash", count: 1, bytes: 1)
        #expect(entry.action == "Moved to Trash")
        #expect(entry.displayAction == TrashWording.adapt("Moved to Trash"))
    }
}
