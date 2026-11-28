import Foundation
import Security

/// The one place Housekeeper reads code signatures (Security framework, `SecStaticCode`). Read-only: nothing is
/// signed, re-signed or written. It gathers raw `Facts`; each module classifies them its own way:
/// `CodeSigning` → `SigningInfo` (Applications), `SigningCheck` → `SigningVerdict` (launch items).
public enum CodeSignature {
    public enum Depth: Sendable {
        /// The signing information only, nothing validated (fast enough for every app in /Applications).
        case information
        /// Also checks that the signature is intact (without re-hashing every page or resource) and whether it
        /// satisfies `anchor apple`. If the signature isn't intact, the signing information isn't read.
        case basicValidity
    }

    /// What the Security framework reported, unclassified.
    public struct Facts: Sendable, Equatable {
        /// `SecStaticCodeCreateWithPath`. Nothing else is read unless this succeeded.
        public var createStatus: OSStatus = errSecSuccess
        /// `SecStaticCodeCheckValidityWithErrors` (basic). `errSecSuccess` when not checked (`.information`).
        public var validityStatus: OSStatus = errSecSuccess
        /// `kSecCodeInfoFlags` (`SecCodeSignatureFlags` raw value).
        public var flags: UInt32 = 0
        public var teamID: String?
        /// Subject summary of the leaf certificate, e.g. "Developer ID Application: Example Ltd (AB12CD34EF)".
        public var certificateName: String?
        /// Only checked at `.basicValidity`.
        public var satisfiesAppleAnchor = false
        /// Description of the validity error, when there was one.
        public var errorText: String?
        /// `SecCodeCopySigningInformation`: `errSecSuccess` once its dictionary was read, the error it returned,
        /// or nil when it wasn't reached (or returned no dictionary).
        public var informationStatus: OSStatus?
        /// The signature names a code identifier (`kSecCodeInfoIdentifier`); unsigned code has none.
        public var hasIdentifier = false
        /// `com.apple.security.application-groups` from the signature's entitlements: the names of the code's group
        /// containers. Empty for unsigned code. M24b; idea from AppWipe (MIT) and WonderBox (MIT).
        public var applicationGroups: [String] = []
    }

    /// Reads the signature of a file or bundle. Never throws: every failure is recorded in the facts.
    public static func facts(for url: URL, depth: Depth) -> Facts {
        var facts = Facts()
        var code: SecStaticCode?
        facts.createStatus = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard facts.createStatus == errSecSuccess, let code else { return facts }

        if depth == .basicValidity {
            var error: Unmanaged<CFError>?
            facts.validityStatus = SecStaticCodeCheckValidityWithErrors(code, basicValidation, nil, &error)
            if let error = error?.takeRetainedValue() { facts.errorText = CFErrorCopyDescription(error) as String? }
            guard facts.validityStatus == errSecSuccess else { return facts }
        }

        var info: CFDictionary?
        let copied = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        if copied != errSecSuccess {
            facts.informationStatus = copied
        } else if let dictionary = info as? [String: Any] {
            facts.informationStatus = errSecSuccess
            facts.flags = (dictionary[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
            facts.teamID = dictionary[kSecCodeInfoTeamIdentifier as String] as? String
            let certificates = dictionary[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
            facts.certificateName = certificates.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
            facts.hasIdentifier = dictionary[kSecCodeInfoIdentifier as String] != nil
            let entitlements = dictionary[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
            facts.applicationGroups = entitlements?["com.apple.security.application-groups"] as? [String] ?? []
        }

        if depth == .basicValidity {
            var requirement: SecRequirement?
            if SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
               let requirement {
                facts.satisfiesAppleAnchor = SecStaticCodeCheckValidity(code, basicValidation, requirement) == errSecSuccess
            }
        }
        return facts
    }

    /// Validates the signature's structure, not every page of the executable or every resource.
    static let basicValidation = SecCSFlags(rawValue: kSecCSDoNotValidateExecutable | kSecCSDoNotValidateResources)

    /// Signed without an identity (`kSecCodeSignatureAdhoc`): anyone can produce this signature.
    public static func isAdHoc(flags: UInt32) -> Bool {
        flags & SecCodeSignatureFlags.adhoc.rawValue != 0
    }

    /// Leaf certificates Apple signs its own software with (they name no vendor and carry no Team ID).
    public static func isAppleSoftwareSigning(_ certificateName: String) -> Bool {
        certificateName == "Software Signing" || certificateName == "macOS Software Signing"
            || certificateName == "Apple Software Signing"
    }

    /// "Developer ID Application: Example Ltd (AB12CD34EF)" → "Example Ltd". Nil when the summary doesn't have the
    /// "<kind>: <holder>" shape or the holder is empty.
    public static func holderName(fromCertificate summary: String) -> String? {
        guard let colon = summary.range(of: ": ") else { return nil }
        var name = String(summary[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
            name = String(name[..<open.lowerBound])
        }
        return name.isEmpty ? nil : name
    }

    /// The Security framework's error text, or its message for `status`.
    public static func describe(_ status: OSStatus, errorText: String?) -> String {
        if let errorText, !errorText.isEmpty { return errorText }
        return (SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)"
    }
}
