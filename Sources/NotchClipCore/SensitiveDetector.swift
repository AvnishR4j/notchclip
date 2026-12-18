import Foundation

/// Spots copied text that looks like a password or a payment card number,
/// so the panel can blur it until you hover.
public enum SensitiveDetector {
    public static func isSensitive(_ string: String) -> Bool {
        looksLikeCardNumber(string) || looksLikePassword(string)
    }

    /// 13 to 19 digits, optionally split by spaces or dashes, passing the Luhn check.
    public static func looksLikeCardNumber(_ string: String) -> Bool {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 30 else { return false }
        var digits = ""
        for ch in trimmed {
            if ch.isASCII, ch.isNumber {
                digits.append(ch)
            } else if ch != " " && ch != "-" {
                return false
            }
        }
        guard (13...19).contains(digits.count) else { return false }
        return luhnValid(digits)
    }

    public static func luhnValid(_ digits: String) -> Bool {
        var sum = 0
        var double = false
        for ch in digits.reversed() {
            guard let value = ch.wholeNumberValue else { return false }
            var d = value
            if double {
                d *= 2
                if d > 9 { d -= 9 }
            }
            sum += d
            double.toggle()
        }
        return !digits.isEmpty && sum % 10 == 0
    }

    /// A single 8 to 64 character token mixing at least three of:
    /// lowercase, uppercase, digits and symbols. URLs, paths and emails are excluded.
    public static func looksLikePassword(_ string: String) -> Bool {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (8...64).contains(s.count) else { return false }
        guard !s.contains(where: { $0.isWhitespace }) else { return false }
        if s.contains("://") || s.hasPrefix("/") || s.hasPrefix("~") || s.hasPrefix("www.") { return false }
        if let at = s.firstIndex(of: "@"), s[at...].contains(".") { return false }

        var lower = false, upper = false, digit = false, symbol = false
        for ch in s {
            if ch.isLowercase { lower = true }
            else if ch.isUppercase { upper = true }
            else if ch.isNumber { digit = true }
            else { symbol = true }
        }
        let classes = [lower, upper, digit, symbol].filter { $0 }.count
        return classes >= 3
    }
}
