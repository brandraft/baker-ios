import Foundation

public enum BakerDecimalParser {
    /// English grouped integers take precedence for a single comma followed by three digits.
    /// A leading zero always denotes a fraction. A single dot always denotes a decimal.
    public static func parse(_ text: String) -> Double? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{202f}", with: " ")
        let normalized: String
        if matches(input, #"[1-9][0-9]{0,2}(,[0-9]{3})+(\.[0-9]+)?"#) {
            normalized = input.replacingOccurrences(of: ",", with: "")
        } else if matches(input, #"[1-9][0-9]{0,2}(\.[0-9]{3})+,[0-9]+"#)
                    || matches(input, #"[1-9][0-9]{0,2}(\.[0-9]{3}){2,}"#) {
            normalized = input.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        } else if matches(input, #"[0-9]{1,3}( [0-9]{3})+([.,][0-9]+)?"#)
                    || matches(input, #"([0-9]+([.,][0-9]*)?|[.,][0-9]+)"#) {
            normalized = input.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")
        } else {
            return nil
        }
        guard let number = Double(normalized), number.isFinite else { return nil }
        return number
    }

    private static func matches(_ input: String, _ pattern: String) -> Bool {
        input.range(of: "^(?:" + pattern + ")$", options: .regularExpression) != nil
    }
}
