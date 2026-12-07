import Foundation

/// Additional context for a specific, known macOS helper registration failure.
public enum HelperRegistrationMessage {
    public static func text(for error: Error) -> String {
        var current: NSError? = error as NSError
        for _ in 0..<5 {
            guard let item = current else { break }
            let description = item.localizedDescription
            let matchesResourceFailure = item.domain == NSOSStatusErrorDomain && item.code == -67056
            let matchesWrappedFailure = description.localizedCaseInsensitiveContains("codesigning failure loading plist")
                && description.range(of: #"(?<!\d)-67056(?!\d)"#, options: .regularExpression) != nil
            if matchesResourceFailure || matchesWrappedFailure {
                return "macOS could not verify this copy’s helper signature (-67056). You can keep using HouseKeeper without the helper. Full Disk Access does not fix code signing."
            }
            current = item.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return error.localizedDescription
    }
}
