import Foundation
import BakerNutrition

/// The ingredients keep the food values the user saved, even if a source food changes.
public struct LedgerRecipeIngredient: Codable, Equatable, Sendable {
    public var foodId: String?
    public var name: String
    public var grams: Double
    public var servingLabel: String?
    public var servingQuantity: Double?
    public var per100g: NutritionValues
    public var nutrientsPer100g: NutrientProfile?

    public init(foodId: String? = nil, name: String, grams: Double, servingLabel: String? = nil,
                servingQuantity: Double? = nil, per100g: NutritionValues, nutrientsPer100g: NutrientProfile? = nil) {
        self.foodId = foodId
        self.name = name
        self.grams = grams
        self.servingLabel = servingLabel
        self.servingQuantity = servingQuantity
        self.per100g = per100g
        self.nutrientsPer100g = nutrientsPer100g
    }
}

public struct LedgerRecipe: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var ingredients: [LedgerRecipeIngredient]
    public var servings: Double?
    public var cookedGrams: Double?
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String = "recipe:\(UUID().uuidString.lowercased())", name: String, ingredients: [LedgerRecipeIngredient],
                servings: Double? = nil, cookedGrams: Double? = nil, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.name = name
        self.ingredients = ingredients
        self.servings = servings
        self.cookedGrams = cookedGrams
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// One serving weighs its share of the batch. Nutrients are rounded only when logging.
    public func asFood() throws -> Food {
        func positive(_ value: Double) -> Bool { value.isFinite && value > 0 }
        guard id.hasPrefix("recipe:"), UUID(uuidString: String(id.dropFirst("recipe:".count))) != nil else {
            throw LedgerRecipeError.invalidRecipe("invalid recipe id")
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !ingredients.isEmpty else {
            throw LedgerRecipeError.invalidRecipe("missing recipe name or ingredients")
        }
        let yield = cookedGrams ?? ingredients.reduce(0) { $0 + $1.grams }
        let count = servings ?? 1
        guard positive(yield), positive(count), positive(yield / count) else {
            throw LedgerRecipeError.invalidRecipe("invalid recipe yield or servings")
        }

        var totals = NutrientProfile()
        var knownKeys = Set(NutrientKey.allCases)
        for ingredient in ingredients {
            guard !ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LedgerRecipeError.invalidRecipe("missing ingredient name")
            }
            guard positive(ingredient.grams), ingredient.servingQuantity.map(positive) ?? true else {
                throw LedgerRecipeError.invalidRecipe("invalid ingredient weight or quantity")
            }
            // Every ingredient has energy and macros, including ingredients without a sparse profile.
            var values = ingredient.nutrientsPer100g ?? NutrientProfile()
            guard LedgerStore.isValid(values) else { throw LedgerRecipeError.invalidRecipe("invalid ingredient nutrient profile") }
            values[.energy] = ingredient.per100g.calories
            values[.protein] = ingredient.per100g.protein
            values[.carbs] = ingredient.per100g.carbs
            values[.fat] = ingredient.per100g.fat
            guard LedgerStore.isValid(values) else { throw LedgerRecipeError.invalidRecipe("invalid ingredient nutrients") }
            knownKeys.formIntersection(values.values.keys)
            totals = totals + values.scaled(by: ingredient.grams / 100)
        }
        let per100g = NutrientProfile(totals.values.filter { knownKeys.contains($0.key) }.mapValues { $0 / yield * 100 })
        guard LedgerStore.isValid(per100g) else { throw LedgerRecipeError.invalidRecipe("invalid recipe nutrients") }
        return Food(id: id, name: name, category: "recipe", source: "recipe", nutrients: per100g,
                    portions: [FoodPortion(label: "1 serving", grams: yield / count), .hundredGrams])
    }

    static func validatedForImport(_ recipes: [Self]) throws -> [Self] {
        guard Set(recipes.map(\.id)).count == recipes.count else { throw LedgerRecipeError.invalidRecipe("duplicate recipe ids") }
        return try recipes.map { recipe in
            _ = try recipe.asFood()
            var incoming = recipe
            incoming.createdAt = LedgerCoding.truncatedToMilliseconds(recipe.createdAt)
            incoming.updatedAt = LedgerCoding.truncatedToMilliseconds(recipe.updatedAt)
            return incoming
        }
    }
}

public enum LedgerRecipeError: Error, Equatable, Sendable {
    case invalidRecipe(String)
    case staleRecipe(String)
}

extension LedgerStore {
    @discardableResult
    public func upsertRecipe(_ recipe: LedgerRecipe) throws -> LedgerRecipe {
        _ = try recipe.asFood()
        var next = snapshot()
        var recipe = recipe
        recipe.updatedAt = LedgerCoding.truncatedToMilliseconds(recipe.updatedAt)
        if let deletedAt = next.deletedRecipes[recipe.id], recipe.updatedAt <= deletedAt {
            throw LedgerRecipeError.staleRecipe(recipe.id)
        }
        if let index = next.recipes.firstIndex(where: { $0.id == recipe.id }) {
            recipe.createdAt = next.recipes[index].createdAt
            next.recipes[index] = recipe
        } else {
            recipe.createdAt = LedgerCoding.truncatedToMilliseconds(recipe.createdAt)
            next.recipes.append(recipe)
        }
        next.deletedRecipes[recipe.id] = nil
        try commit(next)
        return recipe
    }

    public func deleteRecipe(id: String, at date: Date = Date()) throws {
        var next = snapshot()
        guard let index = next.recipes.firstIndex(where: { $0.id == id }) else { return }
        let removed = next.recipes.remove(at: index)
        next.deletedRecipes[id] = LedgerCoding.truncatedToMilliseconds(max(date, removed.updatedAt))
        try commit(next)
    }
}
