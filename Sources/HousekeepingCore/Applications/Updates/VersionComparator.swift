import Foundation

/// Compares version strings the way update feeds use them: numbers numerically
/// (`1.10` > `1.9`), trailing zeros ignored (`1.0` == `1.0.0`), and a letter part after a
/// common prefix marks a pre-release (`1.0b2` < `1.0`, `1.0b2` > `1.0b1`, `1.0rc1` > `1.0b9`).
public enum VersionComparator {
    enum Token: Equatable {
        case number(String) // digits without leading zeros, compared by length then lexically
        case text(String)
    }

    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = tokens(lhs)
        let right = tokens(rhs)
        for index in 0..<min(left.count, right.count) {
            let order = compare(left[index], right[index])
            if order != .orderedSame { return order }
        }
        if left.count == right.count { return .orderedSame }
        // The longer one has extra parts: a number makes it newer (unless only zeros follow),
        // a letter part makes it a pre-release of the shorter one.
        let longerIsLeft = left.count > right.count
        let rest = (longerIsLeft ? left : right).dropFirst(min(left.count, right.count))
        let restIsNewer: Bool
        switch rest.first {
        case .number?:
            if rest.allSatisfy({ $0 == .number("0") }) { return .orderedSame }
            restIsNewer = true
        default:
            restIsNewer = false
        }
        return restIsNewer == longerIsLeft ? .orderedDescending : .orderedAscending
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) == .orderedDescending
    }

    static func compare(_ lhs: Token, _ rhs: Token) -> ComparisonResult {
        switch (lhs, rhs) {
        case (.number(let a), .number(let b)):
            if a.count != b.count { return a.count < b.count ? .orderedAscending : .orderedDescending }
            return a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
        case (.text(let a), .text(let b)):
            return a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
        case (.number, .text):
            return .orderedDescending // 1.0.1 > 1.0b1
        case (.text, .number):
            return .orderedAscending
        }
    }

    /// Digit runs and letter runs; everything else separates. A leading "v" (`v2.1`) is ignored.
    static func tokens(_ version: String) -> [Token] {
        var version = Substring(version.trimmingCharacters(in: .whitespaces))
        if let first = version.first, first == "v" || first == "V",
           version.dropFirst().first?.isNumber == true { version = version.dropFirst() }
        var tokens: [Token] = []
        var current = ""
        var currentIsDigit = false
        func flush() {
            guard !current.isEmpty else { return }
            if currentIsDigit {
                let trimmed = current.drop { $0 == "0" }
                tokens.append(.number(trimmed.isEmpty ? "0" : String(trimmed)))
            } else {
                tokens.append(.text(current.lowercased()))
            }
            current = ""
        }
        for character in version {
            if character.isASCII && character.isNumber {
                if !currentIsDigit { flush() }
                currentIsDigit = true
                current.append(character)
            } else if character.isLetter {
                if currentIsDigit { flush() }
                currentIsDigit = false
                current.append(character)
            } else {
                flush()
            }
        }
        flush()
        return tokens
    }
}
