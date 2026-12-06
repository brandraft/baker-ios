import Foundation

public struct MacroFactorImportCounts: Equatable, Sendable {
    public var hasAdditions: Bool { mealsAdded + foodsAdded > 0 }
    public fileprivate(set) var itemsAdded = 0
    public fileprivate(set) var itemlessMealsAdded = 0
    public fileprivate(set) var missingTimeRows = 0
    public fileprivate(set) var missingMacroRows = 0
    public fileprivate(set) var latestAddedDay: String?
    public fileprivate(set) var mealsAdded = 0, mealsAlreadyPresent = 0, mealsDeleted = 0
    public fileprivate(set) var foodsAdded = 0, foodsAlreadyPresent = 0, foodsDeleted = 0
}

public extension MacroFactorPlan {
    static let mealPrefix = "mf1-"
    static let foodPrefix = "custom:" + mealPrefix

    func counts(in document: LedgerDocument) -> MacroFactorImportCounts {
        additions(in: document).counts
    }

    fileprivate func additions(in document: LedgerDocument) -> (counts: MacroFactorImportCounts, meals: [LedgerMeal], foods: [LedgerFood]) {
        let mealIDs = Set(document.meals.map(\.id))
        let foodIDs = Set(document.customFoods.map(\.id))
        var counts = MacroFactorImportCounts()
        let newMeals = meals.filter { meal in
            if document.deletedMeals[meal.id] != nil { counts.mealsDeleted += 1; return false }
            if mealIDs.contains(meal.id) { counts.mealsAlreadyPresent += 1; return false }
            return true
        }
        let newFoods = foods.filter { food in
            if document.deletedCustomFoods[food.id] != nil { counts.foodsDeleted += 1; return false }
            if foodIDs.contains(food.id) { counts.foodsAlreadyPresent += 1; return false }
            return true
        }
        for meal in newMeals {
            counts.itemsAdded += meal.items.count
            if meal.items.isEmpty { counts.itemlessMealsAdded += 1 }
            if mealsWithoutTime.contains(meal.id) { counts.missingTimeRows += 1 }
            counts.missingMacroRows += missingMacrosByMeal[meal.id, default: 0]
        }
        counts.latestAddedDay = newMeals.lazy.map(\.day).max()
        counts.mealsAdded = newMeals.count
        counts.foodsAdded = newFoods.count
        return (counts, newMeals, newFoods)
    }
}

public extension LedgerDocument {
    var hasMacroFactorHistory: Bool {
        meals.contains { $0.id.hasPrefix(MacroFactorPlan.mealPrefix) }
            || customFoods.contains { $0.id.hasPrefix(MacroFactorPlan.foodPrefix) }
            || deletedMeals.keys.contains { $0.hasPrefix(MacroFactorPlan.mealPrefix) }
            || deletedCustomFoods.keys.contains { $0.hasPrefix(MacroFactorPlan.foodPrefix) }
    }
}

extension LedgerStore {
    @discardableResult
    public func importMacroFactor(_ preview: MacroFactorPlan) throws -> MacroFactorImportCounts {
        var next = snapshot()
        let additions = preview.recheckingOverlap(in: next).additions(in: next)
        if !additions.meals.isEmpty || !additions.foods.isEmpty {
            next.meals.append(contentsOf: additions.meals)
            next.customFoods.append(contentsOf: additions.foods)
            try commit(next)
        }
        return additions.counts
    }

    public func removeMacroFactorHistory() throws {
        var next = snapshot()
        guard next.hasMacroFactorHistory else { return }
        next.meals.removeAll { $0.id.hasPrefix(MacroFactorPlan.mealPrefix) }
        next.customFoods.removeAll { $0.id.hasPrefix(MacroFactorPlan.foodPrefix) }
        next.deletedMeals = next.deletedMeals.filter { !$0.key.hasPrefix(MacroFactorPlan.mealPrefix) }
        next.deletedCustomFoods = next.deletedCustomFoods.filter { !$0.key.hasPrefix(MacroFactorPlan.foodPrefix) }
        try commit(next)
        removeUnreferencedPhotos()
    }
}
