import Foundation
import Security

/// Applications' view of a code signature: `SigningInfo` (apple / developer / adHoc / unsigned / unreadable plus the
/// vendor). Reading goes through `CodeSignature` at `.information` depth: nothing is validated in depth (that would
/// hash every file of a large app) and nothing is changed.
public enum CodeSigning {
    public static func read(_ url: URL) -> SigningInfo {
        info(from: CodeSignature.facts(for: url, depth: .information))
    }

    /// Pure: facts → `SigningInfo`.
    static func info(from facts: CodeSignature.Facts) -> SigningInfo {
        if facts.createStatus == errSecCSUnsigned { return SigningInfo(status: .unsigned) }
        guard facts.createStatus == errSecSuccess else { return SigningInfo(status: .unreadable) }
        if facts.informationStatus == errSecCSUnsigned { return SigningInfo(status: .unsigned) }
        guard facts.informationStatus == errSecSuccess else { return SigningInfo(status: .unreadable) }
        let status = classify(hasSignature: facts.hasIdentifier, flags: facts.flags, teamID: facts.teamID,
                              leafCertificate: facts.certificateName)
        return SigningInfo(status: status, teamID: facts.teamID, vendorName: vendor(fromCertificate: facts.certificateName),
                           applicationGroups: facts.applicationGroups)
    }

    /// Pure classification, so it can be tested without real binaries.
    public static func classify(hasSignature: Bool, flags: UInt32, teamID: String?, leafCertificate: String?) -> SigningInfo.Status {
        guard hasSignature else { return .unsigned }
        if CodeSignature.isAdHoc(flags: flags) { return .adHoc }
        if let teamID, !teamID.isEmpty { return .developer }
        if let leaf = leafCertificate, CodeSignature.isAppleSoftwareSigning(leaf) { return .apple }
        // A certificate without a Team ID (very old Developer ID certificates).
        return leafCertificate == nil ? .adHoc : .developer
    }

    /// "Developer ID Application: Example Ltd (AB12CD34EF)" → "Example Ltd".
    /// Apple's own certificates → "Apple". App Store re-signed apps carry Apple's distribution certificate, which
    /// names no vendor (nil).
    public static func vendor(fromCertificate summary: String?) -> String? {
        guard let summary else { return nil }
        if CodeSignature.isAppleSoftwareSigning(summary) { return "Apple" }
        return CodeSignature.holderName(fromCertificate: summary)
    }

    /// "Copyright © 2019–2026 Example Ltd. All rights reserved." → "Example Ltd".
    public static func vendor(fromCopyright copyright: String) -> String? {
        var text = copyright
        for marker in ["All rights reserved", "All Rights Reserved", "Copyright", "copyright", "©", "(c)", "(C)"] {
            text = text.replacingOccurrences(of: marker, with: " ")
        }
        // Drop years and year ranges, then tidy punctuation.
        text = text.replacingOccurrences(of: #"\b(19|20)\d\d\b"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"^[\s,.\-–—]+|[\s,.\-–—]+$"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        guard text.count >= 2, text.count <= 60 else { return nil }
        return text
    }
}
