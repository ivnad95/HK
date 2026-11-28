import Foundation
import Security

/// Who signed a piece of code, as far as the XPC requirements need it. Read-only (Security framework).
public struct SigningIdentity: Sendable, Equatable {
    public let identifier: String
    public let teamID: String?
    /// The code directory hash (`kSecCodeInfoUnique`).
    public let cdhash: Data?
    public let isAdHoc: Bool

    public init(identifier: String, teamID: String?, cdhash: Data?, isAdHoc: Bool) {
        self.identifier = identifier
        self.teamID = teamID
        self.cdhash = cdhash
        self.isAdHoc = isAdHoc
    }
}

/// The code-signing requirements on both ends of the XPC connection.
///
/// - **Developer ID** (the code has a Team ID): `anchor apple generic and identifier "<id>" and
///   certificate leaf[subject.OU] = "<TEAM>"`. The helper requires the app's identifier and its own Team ID.
/// - **Ad hoc** (development builds, `scripts/bundle.sh`): there is no identity to pin, so the requirement is
///   `identifier "<id>" and cdhash H"<hash>"`: exactly this build of the app. The helper is sealed inside the app's
///   signature, so it can't carry the app's hash; it reads it at launch from the app bundle it lives in, after
///   checking that bundle's signature in full. This binds the helper to its own bundle only; anyone who can rewrite
///   that bundle can also rewrite the helper, so ad-hoc builds are for development, and releases use Developer ID.
/// - Anything else (unsigned, unreadable): no requirement, and the helper refuses every connection.
public enum HelperCodeRequirement {
    public static func requirement(identifier: String, for identity: SigningIdentity) -> String? {
        guard isPlainIdentifier(identifier) else { return nil }
        if !identity.isAdHoc, let team = identity.teamID, isValidTeamID(team) {
            return "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
        }
        if let cdhash = identity.cdhash, cdhash.count == 20 {
            return "identifier \"\(identifier)\" and cdhash H\"\(cdhash.map { String(format: "%02x", $0) }.joined())\""
        }
        return nil
    }

    /// The requirement the helper puts on its clients: the app of its own flavour. Nil = refuse everyone.
    public static func clientRequirement(helperExecutable: URL, identity helper: HelperIdentity = .production) -> String? {
        guard let own = identityOfRunningCode() else { return nil }
        let appID = helper.appBundleID
        if !own.isAdHoc, own.teamID != nil {
            return requirement(identifier: appID,
                               for: SigningIdentity(identifier: appID, teamID: own.teamID, cdhash: nil, isAdHoc: false))
        }
        guard let app = enclosingApp(of: helperExecutable), let identity = identity(ofCodeAt: app, validate: true),
              identity.identifier == appID else { return nil }
        return requirement(identifier: appID, for: identity)
    }

    /// The requirement the app puts on the helper it connects to (from the helper binary in its own bundle).
    public static func helperRequirement(appBundle: URL) -> String? {
        let helper = appBundle.appendingPathComponent(HelperConstants.bundleProgram)
        guard let identity = identity(ofCodeAt: helper, validate: true),
              identity.identifier == HelperConstants.helperIdentifier else { return nil }
        return requirement(identifier: HelperConstants.helperIdentifier, for: identity)
    }

    /// `…/Name.app/Contents/MacOS/tool` → `…/Name.app`.
    public static func enclosingApp(of executable: URL) -> URL? {
        let resolved = URL(fileURLWithPath: PathUtils.realPath(executable.path) ?? executable.path)
        let macOS = resolved.deletingLastPathComponent()
        let contents = macOS.deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        guard macOS.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents", app.pathExtension == "app" else {
            return nil
        }
        return app
    }

    /// Reads (and with `validate`, fully checks) the signature of a file or bundle on disk.
    public static func identity(ofCodeAt url: URL, validate: Bool) -> SigningIdentity? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        if validate, SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil) != errSecSuccess {
            return nil
        }
        return identity(of: code)
    }

    /// The signature of the running process.
    public static func identityOfRunningCode() -> SigningIdentity? {
        var running: SecCode?
        var code: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code else { return nil }
        return identity(of: code)
    }

    private static func identity(of code: SecStaticCode) -> SigningIdentity? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let identifier = dictionary[kSecCodeInfoIdentifier as String] as? String else { return nil }
        let flags = (dictionary[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        return SigningIdentity(identifier: identifier,
                               teamID: dictionary[kSecCodeInfoTeamIdentifier as String] as? String,
                               cdhash: dictionary[kSecCodeInfoUnique as String] as? Data,
                               isAdHoc: CodeSignature.isAdHoc(flags: flags))
    }

    /// Compiles with the Security framework.
    public static func isValid(_ requirement: String) -> Bool {
        var compiled: SecRequirement?
        return SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess && compiled != nil
    }

    static func isValidTeamID(_ team: String) -> Bool {
        team.count == 10 && team.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }

    /// Identifiers are quoted into the requirement language, so only plain reverse-DNS characters are accepted.
    static func isPlainIdentifier(_ identifier: String) -> Bool {
        !identifier.isEmpty && identifier.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }
}
