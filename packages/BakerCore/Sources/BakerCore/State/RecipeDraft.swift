import Foundation
import BakerLedger

/// The original snapshot stays intact until the user confirms the editor.
public struct RecipeDraft: Equatable, Identifiable, Sendable {
    public struct Ingredient: Equatable, Identifiable, Sendable {
        public let id: String
        public let snapshot: LedgerRecipeIngredient
        public var grams: String

        init(_ snapshot: LedgerRecipeIngredient, id: String = UUID().uuidString) {
            self.id = id
            self.snapshot = snapshot
            grams = CustomFoodDraft.format(snapshot.grams)
        }

        var edited: LedgerRecipeIngredient? {
            if grams == CustomFoodDraft.format(snapshot.grams) { return snapshot }
            guard let weight = CustomFoodDraft.parse(grams), weight > 0 else { return nil }
            var item = snapshot
            if weight != item.grams {
                item.servingLabel = nil
                item.servingQuantity = nil
                item.grams = weight
            }
            return item
        }
    }

    public let id: String
    public var name: String
    public var servings: String
    public var cookedGrams: String
    public var ingredients: [Ingredient]
    private let createdAt: Date?

    public init(basket: [FoodSelection]) {
        id = "recipe:\(UUID().uuidString.lowercased())"
        name = ""
        servings = ""
        cookedGrams = ""
        createdAt = nil
        ingredients = basket.map { line in
            let storedFoodID = ScanReviewMatcher.isSyntheticFood(line.food) ? nil : line.food.id
            return Ingredient(LedgerRecipeIngredient(foodId: storedFoodID, name: line.food.name, grams: line.grams,
                servingLabel: line.portion.label, servingQuantity: line.quantity, per100g: line.food.per100g,
                nutrientsPer100g: line.food.nutrients), id: line.id)
        }
    }

    public init(recipe: LedgerRecipe) {
        id = recipe.id
        name = recipe.name
        servings = recipe.servings.map(CustomFoodDraft.fieldText) ?? ""
        cookedGrams = recipe.cookedGrams.map(CustomFoodDraft.fieldText) ?? ""
        ingredients = recipe.ingredients.map { Ingredient($0) }
        createdAt = recipe.createdAt
    }

    public var isEditing: Bool { createdAt != nil }

    public func definition(at date: Date) -> LedgerRecipe? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = CustomFoodDraft.parse(servings)
        let weight = CustomFoodDraft.parse(cookedGrams)
        let items = ingredients.compactMap(\.edited)
        guard !name.isEmpty, !items.isEmpty, items.count == ingredients.count,
              servings.trimmingCharacters(in: .whitespaces).isEmpty || (count ?? 0) > 0,
              cookedGrams.trimmingCharacters(in: .whitespaces).isEmpty || (weight ?? 0) > 0 else { return nil }
        let recipe = LedgerRecipe(id: id, name: name, ingredients: items, servings: count, cookedGrams: weight,
                                  createdAt: createdAt ?? date, updatedAt: date)
        guard (try? recipe.asFood()) != nil else { return nil }
        return recipe
    }
}
