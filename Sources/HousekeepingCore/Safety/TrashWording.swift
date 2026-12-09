import Foundation

/// The word macOS uses for the Trash on this Mac. Finder says "Bin" in British and Australian English, and in the
/// English variants that follow British spelling; everywhere else it says "Trash". On-screen text interpolates
/// `TrashWording.name` so HouseKeeper matches Finder. SF Symbol names, paths (`~/.Trash`), identifiers and the
/// History actions already stored on disk keep "Trash"; `adapt(_:)` translates those stored actions for display.
public enum TrashWording {
    /// "Bin" or "Trash", read once from the user's preferred languages.
    public static let name: String = noun(forPreferredLanguages: Locale.preferredLanguages)

    /// The regions whose English localisation says "Bin": the UK and Australia, and the English variants macOS
    /// maps to British English. Canada and the US say "Trash".
    static let binRegions: Set<String> = ["GB", "AU", "NZ", "IE", "IN", "ZA", "SG", "HK", "MY", "MT", "001", "150"]

    /// The word for the first preferred language: "Bin" for British-style English, otherwise "Trash" (HouseKeeper's
    /// text is English, and Finder in other languages uses neither word).
    public static func noun(forPreferredLanguages languages: [String]) -> String {
        guard let first = languages.first else { return "Trash" }
        let locale = Locale(identifier: first)
        guard locale.language.languageCode?.identifier == "en",
              let region = locale.language.region?.identifier else { return "Trash" }
        return binRegions.contains(region) ? "Bin" : "Trash"
    }

    /// Text written with "Trash" (a stored History action such as "Moved to Trash"), in this Mac's word.
    public static func adapt(_ text: String) -> String { adapt(text, to: name) }

    static func adapt(_ text: String, to noun: String) -> String {
        noun == "Trash" ? text : text.replacingOccurrences(of: "Trash", with: noun)
    }
}
