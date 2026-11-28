import Darwin
import Foundation
import Security
@testable import HousekeepingCore

// Verbatim copies of the two signing readers from before the M7 consolidation (M4 `CodeSigning.read`,
// M5 `SigningCheck.check`), kept only as a test oracle: the consolidated `CodeSignature` must classify
// every fixture (and, opt-in, every app and launch item on the real Mac) exactly as these did.

enum LegacyCodeSigning {
    static let unsignedStatus: OSStatus = -67062

    static func read(_ url: URL) -> SigningInfo {
        var code: SecStaticCode?
        let created = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        if created == unsignedStatus { return SigningInfo(status: .unsigned) }
        guard created == errSecSuccess, let code else { return SigningInfo(status: .unreadable) }
        var info: CFDictionary?
        let copied = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        if copied == unsignedStatus { return SigningInfo(status: .unsigned) }
        guard copied == errSecSuccess, let dictionary = info as? [String: Any] else {
            return SigningInfo(status: .unreadable)
        }
        let flags = (dictionary[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let team = dictionary[kSecCodeInfoTeamIdentifier as String] as? String
        let certificates = dictionary[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
        let leaf = certificates.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        let status = classify(hasSignature: dictionary[kSecCodeInfoIdentifier as String] != nil,
                              flags: flags, teamID: team, leafCertificate: leaf)
        return SigningInfo(status: status, teamID: team, vendorName: vendor(fromCertificate: leaf))
    }

    static func classify(hasSignature: Bool, flags: UInt32, teamID: String?, leafCertificate: String?) -> SigningInfo.Status {
        guard hasSignature else { return .unsigned }
        if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 { return .adHoc }
        if let teamID, !teamID.isEmpty { return .developer }
        if let leaf = leafCertificate, isAppleCertificate(leaf) { return .apple }
        return leafCertificate == nil ? .adHoc : .developer
    }

    static func isAppleCertificate(_ summary: String) -> Bool {
        summary == "Software Signing" || summary == "macOS Software Signing" || summary == "Apple Software Signing"
    }

    static func vendor(fromCertificate summary: String?) -> String? {
        guard let summary else { return nil }
        if isAppleCertificate(summary) { return "Apple" }
        guard let colon = summary.range(of: ": ") else { return nil }
        var name = String(summary[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
            name = String(name[..<open.lowerBound])
        }
        return name.isEmpty ? nil : name
    }
}

enum LegacySigningCheck {
    struct Facts: Equatable {
        var createStatus: OSStatus = errSecSuccess
        var validityStatus: OSStatus = errSecSuccess
        var flags: UInt32 = 0
        var teamID: String?
        var certificateName: String?
        var satisfiesAppleAnchor = false
        var errorText: String?
    }

    static func check(_ url: URL) -> SigningVerdict {
        guard PathUtils.lstatError(url.path) == 0 else { return .missing }
        if !PathUtils.isDirectory(url.path), access(url.path, R_OK) != 0 { return .unreadable }
        return classify(facts(for: url))
    }

    static func facts(for url: URL) -> Facts {
        var facts = Facts()
        var code: SecStaticCode?
        facts.createStatus = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard facts.createStatus == errSecSuccess, let code else { return facts }

        let basic = SecCSFlags(rawValue: kSecCSDoNotValidateExecutable | kSecCSDoNotValidateResources)
        var error: Unmanaged<CFError>?
        facts.validityStatus = SecStaticCodeCheckValidityWithErrors(code, basic, nil, &error)
        if let error = error?.takeRetainedValue() { facts.errorText = CFErrorCopyDescription(error) as String? }
        guard facts.validityStatus == errSecSuccess else { return facts }

        var info: CFDictionary?
        if SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
           let dict = info as? [String: Any] {
            facts.flags = (dict[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
            facts.teamID = dict[kSecCodeInfoTeamIdentifier as String] as? String
            if let certificates = dict[kSecCodeInfoCertificates as String] as? [SecCertificate],
               let leaf = certificates.first {
                facts.certificateName = SecCertificateCopySubjectSummary(leaf) as String?
            }
        }
        var requirement: SecRequirement?
        if SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess, let requirement {
            facts.satisfiesAppleAnchor = SecStaticCodeCheckValidity(code, basic, requirement) == errSecSuccess
        }
        return facts
    }

    static let adHocFlag: UInt32 = 0x0002

    static func classify(_ facts: Facts) -> SigningVerdict {
        if facts.createStatus != errSecSuccess {
            return facts.createStatus == errSecCSUnsigned ? .unsigned : .invalid(describe(facts.createStatus, facts.errorText))
        }
        switch facts.validityStatus {
        case errSecSuccess: break
        case errSecCSUnsigned: return .unsigned
        default: return .invalid(describe(facts.validityStatus, facts.errorText))
        }
        if facts.satisfiesAppleAnchor { return .apple }
        if facts.flags & adHocFlag != 0 { return .adHoc }
        return .developer(teamID: facts.teamID, name: facts.certificateName.map(developerName))
    }

    static func developerName(_ certificate: String) -> String {
        var name = certificate
        if let colon = name.firstIndex(of: ":") { name = String(name[name.index(after: colon)...]) }
        if let paren = name.range(of: " (", options: .backwards) { name = String(name[..<paren.lowerBound]) }
        return name.trimmingCharacters(in: .whitespaces)
    }

    private static func describe(_ status: OSStatus, _ text: String?) -> String {
        if let text, !text.isEmpty { return text }
        return (SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)"
    }
}
