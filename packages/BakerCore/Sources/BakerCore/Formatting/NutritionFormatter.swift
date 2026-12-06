import Foundation

/// Western digits with en_US grouping for every number the app shows.
public struct NutritionFormatter: Sendable {
    public static let shared = NutritionFormatter()
    private static let locale = Locale(identifier: "en_US")
    private static let integerStyle = FloatingPointFormatStyle<Double>.number
        .locale(locale)
        .grouping(.automatic)
        .precision(.fractionLength(0))
    private static let oneDecimalStyle = FloatingPointFormatStyle<Double>.number
        .locale(locale)
        .grouping(.automatic)
        .precision(.fractionLength(0...1))
    private static let twoDecimalStyle = FloatingPointFormatStyle<Double>.number
        .locale(locale)
        .grouping(.automatic)
        .precision(.fractionLength(0...2))

    public init() {}

    public func calories(_ value: Double) -> String {
        groupedInteger(value)
    }

    public func macro(_ value: Double) -> String {
        "\(groupedInteger(value))\u{00A0}g"
    }

    /// A macro's grams without the unit, as the log screens set them beside a quiet "g":
    /// one decimal under 10 g ("6.6"), whole grams from 10 g ("17").
    public func macroAmount(_ value: Double) -> String {
        value < 9.95 ? groupedNumber((value * 10).rounded() / 10) : groupedInteger(value)
    }

    /// A nutrient amount for display (stored values keep full precision): whole units from 10,
    /// one decimal from 1, two decimals below 1, so "28.56 mg" reads "29 mg", "4.06 g" reads
    /// "4.1 g" and a trace stays visible as "0.04 g".
    public func nutrientAmount(_ value: Double) -> String {
        let magnitude = abs(value)
        if magnitude >= 9.95 { return groupedInteger(value) }
        if magnitude >= 0.995 { return groupedNumber((value * 10).rounded() / 10, fractionDigits: 1) }
        return groupedNumber(value, fractionDigits: 2)
    }

    public func number(_ value: Double) -> String {
        groupedNumber(value)
    }

    public func integer(_ value: Int) -> String {
        groupedInteger(Double(value))
    }

    public func percent(_ value: Double) -> String {
        "\(groupedInteger(value))%"
    }

    public func year(_ value: Int) -> String {
        String(value)
    }

    /// A signed decimal, always carrying its sign: `−0.5`, `+0.3`, `0` for zero.
    /// The minus is a true U+2212 minus. Used for the sustainable pace row and
    /// the projection weekly-change pill.
    public func signedNumber(_ value: Double, fractionDigits: Int = 1) -> String {
        let magnitude = abs(value)
        let body = groupedNumber(magnitude, fractionDigits: fractionDigits)
        if value > 0 {
            return "+\(body)"
        }
        if value < 0 {
            return "\u{2212}\(body)"
        }
        return body
    }

    private func groupedInteger(_ value: Double) -> String {
        let rounded = value.rounded()
        let normalized = rounded == 0 ? 0 : rounded
        return normalized.formatted(Self.integerStyle)
    }

    private func groupedNumber(_ value: Double, fractionDigits: Int = 2) -> String {
        let factor = pow(10.0, Double(fractionDigits))
        let rounded = (value * factor).rounded(.toNearestOrEven) / factor
        let normalized = rounded == 0 ? 0 : value
        switch fractionDigits {
        case 0: return groupedInteger(value)
        case 1: return normalized.formatted(Self.oneDecimalStyle)
        case 2: return normalized.formatted(Self.twoDecimalStyle)
        default:
            return normalized.formatted(
                FloatingPointFormatStyle<Double>.number
                    .locale(Self.locale)
                    .grouping(.automatic)
                    .precision(.fractionLength(0...fractionDigits))
            )
        }
    }
}
