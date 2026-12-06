import Foundation
import BakerNutrition

/// Where a barcode lookup result came from.
public enum ProductSource: String, Codable, Equatable, Sendable {
    case baker
    case usdaBranded = "usda_branded"
    case openFoodFacts = "open_food_facts"
    /// Any unrecognized future server source; treated conservatively as non-uploadable.
    case other
}

/// A barcode product mapped to baker's food shape: nutrients per 100 g, a serving
/// portion when the product states one. Liquids are labelled per 100 ml; baker treats
/// 100 ml as 100 g (`isLiquid` says when that happened).
public struct FoodFactsProduct: Equatable, Sendable {
    public var gtin: GTIN
    /// English name when there is one, else the product name. Nil when the product has none.
    public var name: String?
    /// The first listed brand.
    public var brand: String?
    /// Per 100 g (or 100 ml). A missing key means unknown.
    public var nutrients: NutrientProfile
    /// The stated serving, as `1 serving` with its weight. Empty when there is none.
    public var portions: [FoodPortion]
    /// The serving as the label words it, e.g. `1 portion (330 ml)`.
    public var servingText: String?
    /// Values are per 100 ml and serving amounts are millilitres.
    public var isLiquid: Bool
    /// Which database answered the barcode lookup.
    public var source: ProductSource

    public init(gtin: GTIN, name: String?, brand: String?, nutrients: NutrientProfile, portions: [FoodPortion] = [],
                servingText: String? = nil, isLiquid: Bool = false, source: ProductSource = .openFoodFacts) {
        self.gtin = gtin
        self.name = name
        self.brand = brand
        self.nutrients = nutrients
        self.portions = portions
        self.servingText = servingText
        self.isLiquid = isLiquid
        self.source = source
    }

    /// The nutrients baker needs before it logs a food without asking: energy and the three macros.
    public static let requiredKeys: [NutrientKey] = [.energy, .protein, .carbs, .fat]

    /// Energy, protein, carbs and fat are all present, and the product has a name.
    public var isComplete: Bool {
        name != nil && Self.requiredKeys.allSatisfy { nutrients[$0] != nil }
    }

    /// The label term for the serving portion.
    public static let servingLabel = "1 serving"

    init(gtin: GTIN, product: JSONValue) {
        self.gtin = gtin
        name = Self.text(product["product_name_en"]) ?? Self.text(product["product_name"])
        brand = Self.text(product["brands"]).flatMap { brands in
            brands.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        }
        servingText = Self.text(product["serving_size"])
        isLiquid = [servingText, Self.text(product["quantity"])].contains { $0.map(Self.isVolume) ?? false }
        nutrients = Self.nutrients(product["nutriments"])
        if let grams = Self.number(product["serving_quantity"]), grams > 0, grams <= 5_000 {
            portions = [FoodPortion(label: Self.servingLabel, grams: grams)]
        } else {
            portions = []
        }
        source = .openFoodFacts
    }

    // MARK: Nutrients

    /// `<off key>_100g` → baker key and the factor from Open Food Facts' unit. Open Food Facts
    /// stores every mass nutrient's `_100g` value in grams, whatever unit the label used.
    static let mapping: [(off: String, key: NutrientKey, factor: Double)] = [
        ("proteins", .protein, 1),
        ("carbohydrates", .carbs, 1),
        ("fat", .fat, 1),
        ("fiber", .fiber, 1),
        ("sugars", .sugars, 1),
        ("added-sugars", .addedSugars, 1),
        ("saturated-fat", .saturatedFat, 1),
        ("trans-fat", .transFat, 1),
        ("cholesterol", .cholesterol, 1_000),
        ("sodium", .sodium, 1_000),
        ("potassium", .potassium, 1_000),
        ("calcium", .calcium, 1_000),
        ("iron", .iron, 1_000),
        ("magnesium", .magnesium, 1_000),
        ("phosphorus", .phosphorus, 1_000),
        ("zinc", .zinc, 1_000),
        ("vitamin-a", .vitaminA, 1_000_000),
        ("vitamin-c", .vitaminC, 1_000),
        ("vitamin-d", .vitaminD, 1_000_000),
        ("vitamin-e", .vitaminE, 1_000),
        ("vitamin-k", .vitaminK, 1_000_000),
        ("vitamin-b1", .thiamin, 1_000),
        ("vitamin-b2", .riboflavin, 1_000),
        ("vitamin-pp", .niacin, 1_000),
        ("vitamin-b6", .vitaminB6, 1_000),
        ("vitamin-b9", .folate, 1_000_000),
        ("vitamin-b12", .vitaminB12, 1_000_000),
        ("caffeine", .caffeine, 1_000),
    ]

    /// kJ per kcal.
    static let kilojoulesPerKilocalorie = 4.184
    /// Sodium is 40% of salt by weight: sodium = salt / 2.5.
    static let saltToSodium = 1 / 2.5

    static func nutrients(_ nutriments: JSONValue?) -> NutrientProfile {
        var profile = NutrientProfile()
        func value(_ key: String) -> Double? {
            number(nutriments?["\(key)_100g"]).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }
        if let kcal = value("energy-kcal") {
            profile[.energy] = kcal
        } else if let kilojoules = value("energy-kj") ?? value("energy") {
            profile[.energy] = kilojoules / kilojoulesPerKilocalorie
        }
        for entry in mapping {
            if let amount = value(entry.off) { profile[entry.key] = amount * entry.factor }
        }
        if profile[.sodium] == nil, let salt = value("salt") {
            profile[.sodium] = salt * saltToSodium * 1_000
        }
        // Alcohol is stored as % vol, not grams; it is left out rather than guessed.
        return profile
    }

    // MARK: Values

    static func number(_ value: JSONValue?) -> Double? {
        switch value {
        case let .number(number)?: return number
        case let .string(text)?: return Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        default: return nil
        }
    }

    static func text(_ value: JSONValue?) -> String? {
        guard case let .string(text)? = value else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// `330 ml`, `1 portion (25 cl)`, `1.5 L`, `12 fl oz`.
    static func isVolume(_ text: String) -> Bool {
        text.range(of: #"\d\s*(ml|cl|dl|l|fl\.?\s?oz)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
