import Foundation

/// Versions recorded with every meal computed on the device, so a food bank or prompt update
/// never silently rewrites history. Meals logged before the food bank carry the retired seed
/// catalog's versions here; the key names are kept so they still decode.
public struct CatalogVersions: Codable, Equatable, Hashable, Sendable {
    /// The food bank `dataVersion` (or the retired catalog's data version on older meals).
    public var nutritionDataVersion: String
    /// How grams were chosen: the food bank version for searched foods, `model-grams-v1` for
    /// analysed meals whose grams start from the model's estimate.
    public var portionModelVersion: String
    /// `PerceptionPrompt.schemaVersion` for analysed meals, `none` for searched foods.
    public var promptSchemaVersion: String

    public init(nutritionDataVersion: String, portionModelVersion: String, promptSchemaVersion: String) {
        self.nutritionDataVersion = nutritionDataVersion
        self.portionModelVersion = portionModelVersion
        self.promptSchemaVersion = promptSchemaVersion
    }

    enum CodingKeys: String, CodingKey {
        case nutritionDataVersion = "nutrition_data_version"
        case portionModelVersion = "portion_model_version"
        case promptSchemaVersion = "prompt_schema_version"
    }
}

/// Calories and the three macros, as screens show them.
public struct NutritionValues: Codable, Equatable, Hashable, Sendable {
    public var calories: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double

    public init(calories: Double, protein: Double, carbs: Double, fat: Double) {
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }

    public static let zero = NutritionValues(calories: 0, protein: 0, carbs: 0, fat: 0)
}
