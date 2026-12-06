import Foundation

/// Physical dimensions of the captured meal scene measured from on-device absolute depth + camera intrinsics.
public struct SceneScale: Codable, Equatable, Hashable, Sendable {
    public var distanceCm: Double
    public var frameWidthCm: Double
    public var frameHeightCm: Double

    public init(distanceCm: Double, frameWidthCm: Double, frameHeightCm: Double) {
        self.distanceCm = distanceCm
        self.frameWidthCm = frameWidthCm
        self.frameHeightCm = frameHeightCm
    }

    public var isValid: Bool {
        distanceCm.isFinite && (10...200).contains(distanceCm)
            && frameWidthCm.isFinite && (5...250).contains(frameWidthCm)
            && frameHeightCm.isFinite && (5...250).contains(frameHeightCm)
    }

    /// Single-line physical scale cue injected into the photo user prompt.
    public var promptNote: String {
        let posix = Locale(identifier: "en_US_POSIX")
        let width = String(format: "%.1f", locale: posix, frameWidthCm)
        let height = String(format: "%.1f", locale: posix, frameHeightCm)
        let dist = String(format: "%.0f", locale: posix, distanceCm)
        return "Camera depth measurement: this photo spans \(width) cm × \(height) cm at the center of the meal (camera \(dist) cm away)."
    }
}

/// What a model is asked to look at: a meal photo (optionally with measured physical scale)
/// or the user's own words.
public enum PerceptionInput: Equatable, Sendable {
    /// A JPEG the user chose to analyse, plus optional camera-measured physical scale.
    case photo(Data, scale: SceneScale? = nil)
    /// A typed description, e.g. "2 eggs scrambled with butter and a slice of toast".
    case description(String)

    public static let maxDescriptionLength = 500
}

/// One food or drink the model identified, with its estimated grams and direct nutrition totals.
public struct PerceivedItem: Codable, Equatable, Hashable, Sendable {
    /// Clear food description, e.g. "cooked penne pasta" or "grilled skinless chicken thigh".
    public var description: String
    /// The model's estimate of the visible or described amount; an editable default.
    public var grams: Double
    /// An optional household measure, e.g. "1.5 cup".
    public var household: String?
    /// 0…1, or nil when the provider gave none.
    public var confidence: Double?
    /// Direct nutrition estimate for `grams` (calories, protein, carbs, fat). Optional so
    /// older saved ledger entries continue to decode.
    public var nutrition: NutritionValues?
    /// Estimated alcohol grams for alcoholic beverages (0 or nil for non-alcoholic items).
    public var alcoholGrams: Double?

    public init(
        description: String,
        grams: Double,
        household: String? = nil,
        confidence: Double? = nil,
        nutrition: NutritionValues? = nil,
        alcoholGrams: Double? = nil
    ) {
        self.description = description
        self.grams = grams
        self.household = household
        self.confidence = confidence
        self.nutrition = nutrition
        self.alcoholGrams = alcoholGrams
    }

    /// Implied per-100 g values from the model's direct nutrition estimate (2-decimal precision
    /// to avoid rounding drift when scaled back to `grams`).
    public var per100g: NutritionValues? {
        guard let nutrition, grams > 0 else { return nil }
        let factor = 100 / grams
        func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        return NutritionValues(
            calories: round2(nutrition.calories * factor),
            protein: round2(nutrition.protein * factor),
            carbs: round2(nutrition.carbs * factor),
            fat: round2(nutrition.fat * factor)
        )
    }

    /// Implied alcohol grams per 100 g when `alcoholGrams` is positive.
    public var alcoholPer100g: Double? {
        guard let alcoholGrams, alcoholGrams > 0, grams > 0 else { return nil }
        return ((alcoholGrams * 100 / grams) * 100).rounded() / 100
    }
}

public enum PerceptionOutcome: Equatable, Sendable {
    case items([PerceivedItem], dish: String? = nil)
    case notFood
}

/// Provider output rejected before anything is shown or saved.
public struct PerceptionRejection: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
}

/// Validates untrusted provider output against the v3 direct-nutrition items contract
/// (`PerceptionPrompt`), enforces macro/calorie physical consistency, and merges duplicates.
public enum Perception {
    public static let maxItems = 20
    public static let minItemGrams = 0.1
    public static let maxItemGrams = 2_000.0
    public static let maxItemCalories = 10_000.0
    public static let maxDescriptionLength = 120
    public static let maxHouseholdLength = 40

    public static func outcome(data: Data) throws -> PerceptionOutcome {
        guard let json = try? JSONValue(data: data) else { throw PerceptionRejection("Provider response was not JSON") }
        return try outcome(json: json)
    }

    public static func outcome(json: JSONValue) throws -> PerceptionOutcome {
        let body = json["result"] ?? json
        guard case let .object(fields) = body else { throw PerceptionRejection("Provider response must be an object") }

        if let error = fields["error"], !error.isNull {
            guard error == .string("NOT_FOOD") else { throw PerceptionRejection("perception.error must be NOT_FOOD") }
            return .notFood
        }
        guard case let .array(rawItems)? = fields["items"] else { throw PerceptionRejection("perception.items is required") }
        guard (1...maxItems).contains(rawItems.count) else {
            throw PerceptionRejection("perception.items must hold 1 to \(maxItems) items")
        }
        let parsed = try rawItems.enumerated().map { index, raw in try item(raw, path: "perception.items.\(index)") }
        let dish: String? = {
            guard let rawDish = fields["dish"]?.stringValue else { return nil }
            let trimmed = collapsed(rawDish)
            guard !trimmed.isEmpty, trimmed.count <= maxDescriptionLength else { return nil }
            return trimmed
        }()
        return .items(deduplicate(parsed), dish: dish)
    }

    private static func item(_ raw: JSONValue, path: String) throws -> PerceivedItem {
        guard case .object = raw else { throw PerceptionRejection("\(path) must be an object") }
        guard let text = raw["description"]?.stringValue else { throw PerceptionRejection("\(path).description is required") }
        let description = collapsed(text)
        guard !description.isEmpty, description.count <= maxDescriptionLength else {
            throw PerceptionRejection("\(path).description must be 1 to \(maxDescriptionLength) characters")
        }
        guard let rawGrams = raw["grams"]?.numberValue, rawGrams.isFinite, rawGrams > 0, rawGrams <= maxItemGrams else {
            throw PerceptionRejection("\(path).grams must be above 0 and at most \(Int(maxItemGrams))")
        }
        guard let rawKcal = raw["kcal"]?.numberValue, rawKcal.isFinite, rawKcal >= 0, rawKcal <= maxItemCalories else {
            throw PerceptionRejection("\(path).kcal must be between 0 and \(Int(maxItemCalories))")
        }
        guard let rawProtein = raw["protein_g"]?.numberValue, rawProtein.isFinite, rawProtein >= 0, rawProtein <= maxItemGrams else {
            throw PerceptionRejection("\(path).protein_g must be between 0 and \(Int(maxItemGrams))")
        }
        guard let rawCarbs = raw["carb_g"]?.numberValue, rawCarbs.isFinite, rawCarbs >= 0, rawCarbs <= maxItemGrams else {
            throw PerceptionRejection("\(path).carb_g must be between 0 and \(Int(maxItemGrams))")
        }
        guard let rawFat = raw["fat_g"]?.numberValue, rawFat.isFinite, rawFat >= 0, rawFat <= maxItemGrams else {
            throw PerceptionRejection("\(path).fat_g must be between 0 and \(Int(maxItemGrams))")
        }
        var rawAlcohol = 0.0
        if let alcoholValue = raw["alcohol_g"], !alcoholValue.isNull {
            guard let value = alcoholValue.numberValue, value.isFinite, value >= 0, value <= maxItemGrams else {
                throw PerceptionRejection("\(path).alcohol_g must be between 0 and \(Int(maxItemGrams))")
            }
            rawAlcohol = value
        }

        var household: String?
        if let value = raw["household"], !value.isNull {
            guard let text = value.stringValue else { throw PerceptionRejection("\(path).household must be a string or null") }
            let trimmed = collapsed(text)
            guard trimmed.count <= maxHouseholdLength else {
                throw PerceptionRejection("\(path).household must be at most \(maxHouseholdLength) characters")
            }
            household = trimmed.isEmpty ? nil : trimmed
        }
        var confidence: Double?
        if let value = raw["confidence"], !value.isNull {
            guard let number = value.numberValue, number >= 0, number <= 1 else {
                throw PerceptionRejection("\(path).confidence must be a number between 0 and 1")
            }
            confidence = number
        }

        let grams = max(minItemGrams, (rawGrams * 10).rounded() / 10)
        let sanitized = sanitizeNutrition(
            grams: grams,
            kcal: rawKcal,
            protein: rawProtein,
            carbs: rawCarbs,
            fat: rawFat,
            alcohol: rawAlcohol
        )
        return PerceivedItem(
            description: description,
            grams: grams,
            household: household,
            confidence: confidence,
            nutrition: sanitized.nutrition,
            alcoholGrams: sanitized.alcohol > 0 ? sanitized.alcohol : nil
        )
    }

    /// Enforces basic physical invariants: macro + alcohol mass cannot exceed total grams,
    /// kcal cannot exceed pure fat (9 kcal/g), and kcal stays consistent with 4P + 4C + 9F + 7A.
    public static func sanitizeNutrition(
        grams: Double,
        kcal: Double,
        protein: Double,
        carbs: Double,
        fat: Double,
        alcohol: Double = 0
    ) -> (nutrition: NutritionValues, alcohol: Double) {
        var p = max(0, protein)
        var c = max(0, carbs)
        var f = max(0, fat)
        var a = max(0, alcohol)
        let macroMass = p + c + f + a
        if macroMass > grams, grams > 0 {
            let scale = grams / macroMass
            p *= scale
            c *= scale
            f *= scale
            a *= scale
        }
        let macroKcal = 4 * p + 4 * c + 9 * f + 7 * a
        let maxPhysicalKcal = 9 * grams
        let rawKcal = max(0, kcal)
        let inconsistent = abs(rawKcal - macroKcal) > max(25.0, 0.20 * macroKcal) || rawKcal > maxPhysicalKcal
        let reconciledKcal = min(maxPhysicalKcal, inconsistent ? macroKcal : rawKcal)
        func round1(_ value: Double) -> Double { (value * 10).rounded() / 10 }
        return (
            NutritionValues(
                calories: round1(reconciledKcal),
                protein: round1(p),
                carbs: round1(c),
                fat: round1(f)
            ),
            round1(a)
        )
    }

    /// Removes duplicate items sharing the exact same normalized stem set, keeping the heavier
    /// estimate in the first item's position so a fragment cannot shadow the main portion.
    public static func deduplicate(_ items: [PerceivedItem]) -> [PerceivedItem] {
        var indexByKey: [String: Int] = [:]
        var result: [PerceivedItem] = []
        result.reserveCapacity(items.count)
        for item in items {
            let key = normalizedDedupeKey(item.description)
            if key.isEmpty {
                result.append(item)
            } else if let existingIndex = indexByKey[key] {
                if item.grams > result[existingIndex].grams {
                    result[existingIndex] = item
                }
            } else {
                indexByKey[key] = result.count
                result.append(item)
            }
        }
        return result
    }

    private static func normalizedDedupeKey(_ description: String) -> String {
        FoodSearchText.tokens(description)
            .filter { !FoodSearchText.optionalWords.contains($0) }
            .map(FoodSearchText.stem)
            .sorted()
            .joined(separator: " ")
    }

    private static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
