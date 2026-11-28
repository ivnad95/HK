import Darwin
import Foundation
import Security

/// Signing status of a launch item's target, read with the Security framework.
public enum SigningVerdict: Sendable, Hashable {
    /// Signed by Apple (satisfies `anchor apple`). Such items are never listed.
    case apple
    /// Valid signature from a certificate issued by Apple to a developer.
    case developer(teamID: String?, name: String?)
    /// Signed without an identity: nobody vouches for it.
    case adHoc
    case unsigned
    case invalid(String)
    /// The target file doesn't exist.
    case missing
    /// The program isn't readable by this user (e.g. a root-only helper), so it can't be checked.
    case unreadable
    /// No single file to check (e.g. an inline shell command).
    case notApplicable

    /// v1's stand-in for malware scanning: launch items nobody has signed are flagged.
    public var isFlagged: Bool {
        switch self {
        case .adHoc, .unsigned, .invalid, .notApplicable: true
        case .apple, .developer, .missing, .unreadable: false
        }
    }

    public var label: String {
        switch self {
        case .apple: "Signed by Apple"
        case .developer(let team, let name):
            "Signed" + (name.map { " by \($0)" } ?? "") + (team.map { " (\($0))" } ?? "")
        case .adHoc: "Ad-hoc signature (no developer identity)"
        case .unsigned: "Unsigned"
        case .invalid(let reason): "Signature not valid: \(reason)"
        case .missing: "Program missing"
        case .unreadable: "Signature can't be checked (program is readable only by the system)"
        case .notApplicable: "Runs an inline command (can't be signed)"
        }
    }
}

/// Launch items' view of a code signature: `SigningVerdict`. Reading goes through `CodeSignature` at
/// `.basicValidity` depth (structure checked, pages and resources not re-hashed: fast enough for a launch-item list).
public enum SigningCheck {
    typealias Facts = CodeSignature.Facts

    /// Checks the signature of a file or bundle. Read-only.
    public static func check(_ url: URL) -> SigningVerdict {
        guard PathUtils.lstatError(url.path) == 0 else { return .missing }
        if !PathUtils.isDirectory(url.path), access(url.path, R_OK) != 0 { return .unreadable }
        return classify(facts(for: url))
    }

    static func facts(for url: URL) -> Facts {
        CodeSignature.facts(for: url, depth: .basicValidity)
    }

    /// Pure: facts → verdict.
    static func classify(_ facts: Facts) -> SigningVerdict {
        if facts.createStatus != errSecSuccess {
            return facts.createStatus == errSecCSUnsigned
                ? .unsigned : .invalid(CodeSignature.describe(facts.createStatus, errorText: facts.errorText))
        }
        switch facts.validityStatus {
        case errSecSuccess: break
        case errSecCSUnsigned: return .unsigned
        default: return .invalid(CodeSignature.describe(facts.validityStatus, errorText: facts.errorText))
        }
        if facts.satisfiesAppleAnchor { return .apple }
        if CodeSignature.isAdHoc(flags: facts.flags) { return .adHoc }
        return .developer(teamID: facts.teamID, name: facts.certificateName.map(developerName))
    }

    /// "Developer ID Application: Acme Inc (ABCDE12345)" → "Acme Inc". Kept as M5 wrote it (it also names
    /// summaries without ": "), so the launch-item labels don't change; Applications uses
    /// `CodeSignature.holderName`.
    static func developerName(_ certificate: String) -> String {
        var name = certificate
        if let colon = name.firstIndex(of: ":") { name = String(name[name.index(after: colon)...]) }
        if let paren = name.range(of: " (", options: .backwards) { name = String(name[..<paren.lowerBound]) }
        return name.trimmingCharacters(in: .whitespaces)
    }
}
