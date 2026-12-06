import Foundation

/// A retail barcode number, normalised so one product has one key: EAN-13, UPC-A, UPC-E and
/// EAN-8 become GTIN-13 (UPC-A gains a leading 0, UPC-E is expanded to UPC-A first, EAN-8 is
/// zero-padded); a 14-digit GTIN stays GTIN-14 unless it is a padded GTIN-13. The GS1 check
/// digit is always verified.
public struct GTIN: Hashable, Codable, Sendable, CustomStringConvertible {
    /// 13 or 14 digits.
    public let value: String

    /// What a scanner reported the code as.
    public enum Symbology: Sendable {
        case ean13, ean8, upcA, upcE
    }

    /// A scanned payload of a known symbology.
    public init?(scanned payload: String, symbology: Symbology) {
        let digits = payload.filter { !$0.isWhitespace }
        guard !digits.isEmpty, digits.allSatisfy(\.isASCIIDigit) else { return nil }
        switch symbology {
        case .ean13 where digits.count == 13, .upcA where digits.count == 12, .ean8 where digits.count == 8:
            self.init(checked: digits)
        case .upcE:
            guard let upcA = Self.expandUPCE(digits) else { return nil }
            self.init(checked: upcA)
        default:
            return nil
        }
    }

    /// A number the user typed: 8 digits are EAN-8, or UPC-E when they are not a valid EAN-8;
    /// 12 are UPC-A, 13 EAN-13, 14 GTIN-14. Spaces and dashes are ignored.
    public init?(entered text: String) {
        let digits = text.filter { !$0.isWhitespace && $0 != "-" }
        guard digits.allSatisfy(\.isASCIIDigit) else { return nil }
        switch digits.count {
        case 8:
            if let ean8 = GTIN(checked: digits) {
                self = ean8
            } else if let upcA = Self.expandUPCE(digits), let expanded = GTIN(checked: upcA) {
                self = expanded
            } else {
                return nil
            }
        case 12, 13, 14:
            self.init(checked: digits)
        default:
            return nil
        }
    }

    /// Validates the check digit of an 8-, 12-, 13- or 14-digit GTIN and normalises it.
    private init?(checked digits: String) {
        guard [8, 12, 13, 14].contains(digits.count), Self.hasValidCheckDigit(digits) else { return nil }
        var value = String(repeating: "0", count: max(0, 13 - digits.count)) + digits
        if value.count == 14, value.hasPrefix("0") { value.removeFirst() }
        self.value = value
    }

    public var description: String { value }

    /// The code Open Food Facts stores: leading zeros dropped, then padded to 8 digits for
    /// short codes and 13 otherwise (its own normalisation).
    public var openFoodFactsCode: String {
        let trimmed = String(value.drop(while: { $0 == "0" }))
        let width = trimmed.count <= 8 ? 8 : max(13, trimmed.count)
        return String(repeating: "0", count: width - trimmed.count) + trimmed
    }

    /// GS1 mod-10: weights 3 and 1 alternate from the digit left of the check digit.
    public static func hasValidCheckDigit(_ digits: String) -> Bool {
        let numbers = digits.compactMap(\.wholeNumberValue)
        guard numbers.count == digits.count, numbers.count >= 2, let check = numbers.last else { return false }
        return checkDigit(for: Array(numbers.dropLast())) == check
    }

    static func checkDigit(for body: [Int]) -> Int {
        let sum = body.reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        return (10 - sum % 10) % 10
    }

    /// UPC-E (6 digits, 7 with number system, or 8 with check digit) as its 12-digit UPC-A.
    /// Only number systems 0 and 1 exist. Returns nil when a given check digit does not match.
    public static func expandUPCE(_ code: String) -> String? {
        let digits = code.compactMap(\.wholeNumberValue)
        guard digits.count == code.count else { return nil }
        let numberSystem: Int
        let body: [Int]
        var givenCheck: Int?
        switch digits.count {
        case 6: numberSystem = 0; body = digits
        case 7: numberSystem = digits[0]; body = Array(digits[1...])
        case 8: numberSystem = digits[0]; body = Array(digits[1...6]); givenCheck = digits[7]
        default: return nil
        }
        guard numberSystem == 0 || numberSystem == 1 else { return nil }
        let manufacturer: [Int]
        let product: [Int]
        switch body[5] {
        case 0, 1, 2:
            manufacturer = [body[0], body[1], body[5], 0, 0]
            product = [0, 0, body[2], body[3], body[4]]
        case 3:
            manufacturer = [body[0], body[1], body[2], 0, 0]
            product = [0, 0, 0, body[3], body[4]]
        case 4:
            manufacturer = [body[0], body[1], body[2], body[3], 0]
            product = [0, 0, 0, 0, body[4]]
        default:
            manufacturer = Array(body[0...4])
            product = [0, 0, 0, 0, body[5]]
        }
        let upcBody = [numberSystem] + manufacturer + product
        let check = checkDigit(for: upcBody)
        if let givenCheck, givenCheck != check { return nil }
        return (upcBody + [check]).map(String.init).joined()
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
