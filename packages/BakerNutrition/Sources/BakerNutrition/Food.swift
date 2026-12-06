import Foundation

/// The 30 nutrients a food can carry, per docs/food-bank.md. Raw values are the
/// persisted keys; the unit is part of the name.
public enum NutrientKey: String, CaseIterable, Codable, Hashable, Sendable {
    case energy = "energy_kcal"
    case protein = "protein_g"
    case carbs = "carbs_g"
    case fat = "fat_g"
    case fiber = "fiber_g"
    case sugars = "sugars_g"
    case addedSugars = "added_sugars_g"
    case saturatedFat = "sat_fat_g"
    case transFat = "trans_fat_g"
    case cholesterol = "cholesterol_mg"
    case sodium = "sodium_mg"
    case potassium = "potassium_mg"
    case calcium = "calcium_mg"
    case iron = "iron_mg"
    case magnesium = "magnesium_mg"
    case phosphorus = "phosphorus_mg"
    case zinc = "zinc_mg"
    case vitaminA = "vitamin_a_mcg_rae"
    case vitaminC = "vitamin_c_mg"
    case vitaminD = "vitamin_d_mcg"
    case vitaminE = "vitamin_e_mg"
    case vitaminK = "vitamin_k_mcg"
    case thiamin = "thiamin_mg"
    case riboflavin = "riboflavin_mg"
    case niacin = "niacin_mg"
    case vitaminB6 = "vitamin_b6_mg"
    case folate = "folate_mcg_dfe"
    case vitaminB12 = "vitamin_b12_mcg"
    case caffeine = "caffeine_mg"
    case alcohol = "alcohol_g"

    /// "kcal", "g", "mg" or "mcg". Vitamin A is RAE and folate is DFE.
    public var unit: String {
        let raw = rawValue
        if raw.hasSuffix("_kcal") { return "kcal" }
        if raw.hasSuffix("_mg") { return "mg" }
        if raw.hasSuffix("_g") { return "g" }
        return "mcg"
    }
}

/// Nutrient amounts keyed by `NutrientKey`. A missing key means unknown, not zero.
/// Encodes as `{"energy_kcal": 52, ...}`.
public struct NutrientProfile: Codable, Equatable, Hashable, Sendable {
    public private(set) var values: [NutrientKey: Double]

    public init(_ values: [NutrientKey: Double] = [:]) {
        self.values = values
    }

    public subscript(key: NutrientKey) -> Double? {
        get { values[key] }
        set { values[key] = newValue }
    }

    public var isEmpty: Bool { values.isEmpty }

    /// Every present value multiplied by `factor`; absent values stay absent.
    public func scaled(by factor: Double) -> NutrientProfile {
        NutrientProfile(values.mapValues { $0 * factor })
    }

    /// Sum of two profiles. A key is present when either side knows it, so a
    /// meal total covers the known parts of the meal.
    public static func + (lhs: NutrientProfile, rhs: NutrientProfile) -> NutrientProfile {
        NutrientProfile(lhs.values.merging(rhs.values, uniquingKeysWith: +))
    }

    /// Calories and the three macros for screens; unknown values read as zero.
    public var nutritionValues: NutritionValues {
        NutritionValues(
            calories: values[.energy] ?? 0,
            protein: values[.protein] ?? 0,
            carbs: values[.carbs] ?? 0,
            fat: values[.fat] ?? 0
        )
    }

    private struct Key: CodingKey {
        let nutrient: NutrientKey
        var stringValue: String { nutrient.rawValue }
        var intValue: Int? { nil }

        init(_ nutrient: NutrientKey) { self.nutrient = nutrient }
        init?(intValue: Int) { return nil }
        init?(stringValue: String) {
            guard let nutrient = NutrientKey(rawValue: stringValue) else { return nil }
            self.init(nutrient)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let keys = container.allKeys
        values = Dictionary(minimumCapacity: keys.count)
        for key in keys {
            values[key.nutrient] = try container.decode(Double.self, forKey: key)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for (key, value) in values {
            try container.encode(value, forKey: Key(key))
        }
    }
}

public extension NutritionValues {
    init(_ profile: NutrientProfile) {
        self = profile.nutritionValues
    }
}

/// A household measure with its weight, e.g. `1 cup` = 158 g.
public struct FoodPortion: Codable, Equatable, Hashable, Sendable {
    public var label: String
    public var grams: Double

    public init(label: String, grams: Double) {
        self.label = label
        self.grams = grams
    }

    public static let hundredGrams = FoodPortion(label: "100 g", grams: 100)
}

/// One food with nutrients per 100 g. See docs/food-bank.md.
public struct Food: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// `fdc:<fdcId>`, `off:<gtin>` or `custom:<uuid>`.
    public var id: String
    public var name: String
    /// Hand-written everyday names (`aliases.json`).
    public var aliases: [String]
    /// The source's own description when the display name was shortened ("Rice, white, cooked,
    /// NS as to fat"); searchable, never shown.
    public var sourceName: String?
    public var category: String
    /// Source key from FoodBank/sources.json.
    public var source: String
    /// Per 100 g.
    public var nutrients: NutrientProfile
    /// Always includes `100 g`.
    public var portions: [FoodPortion]

    public init(
        id: String,
        name: String,
        aliases: [String] = [],
        sourceName: String? = nil,
        category: String,
        source: String,
        nutrients: NutrientProfile,
        portions: [FoodPortion] = [.hundredGrams]
    ) {
        self.id = id
        self.name = name
        self.aliases = aliases
        self.sourceName = sourceName
        self.category = category
        self.source = source
        self.nutrients = nutrients
        self.portions = portions.contains(where: { $0.label == FoodPortion.hundredGrams.label })
            ? portions
            : [.hundredGrams] + portions
    }

    /// Nutrients for an amount in grams: per-100 g × grams / 100.
    public func nutrients(grams: Double) -> NutrientProfile {
        nutrients.scaled(by: grams / 100)
    }

    /// Nutrients for `quantity` × `portion`.
    public func nutrients(for portion: FoodPortion, quantity: Double = 1) -> NutrientProfile {
        nutrients(grams: portion.grams * quantity)
    }

    /// Calories and macros per 100 g for screens.
    public var per100g: NutritionValues { nutrients.nutritionValues }
}
