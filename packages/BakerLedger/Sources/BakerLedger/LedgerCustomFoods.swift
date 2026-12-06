import Foundation
import BakerNutrition

public enum LedgerFoodError: Error, Equatable, Sendable {
    case invalidFood(String)
}

extension LedgerStore {
    /// Custom foods, by name.
    public func customFoods() -> [LedgerFood] {
        snapshot().customFoods.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    public func customFood(id: String) -> LedgerFood? {
        snapshot().customFoods.first { $0.id == id }
    }

    /// The most recently updated custom food saved for `barcode`.
    public func customFood(barcode: String) -> LedgerFood? {
        snapshot().customFoods.filter { $0.barcode == barcode }.max { $0.updatedAt < $1.updatedAt }
    }

    /// Inserts or replaces a custom food by ID. `createdAt` of an existing food is kept.
    @discardableResult
    public func upsertCustomFood(_ food: LedgerFood) throws -> LedgerFood {
        var food = try Self.validated(food)
        var next = snapshot()
        next.deletedCustomFoods[food.id] = nil
        if let index = next.customFoods.firstIndex(where: { $0.id == food.id }) {
            food.createdAt = next.customFoods[index].createdAt
            next.customFoods[index] = food
        } else {
            next.customFoods.append(food)
        }
        try commit(next)
        return food
    }

    /// Removes a library food, preserving every meal's saved values. Repeated deletion is a no-op.
    public func deleteCustomFood(id: String, at date: Date = Date()) throws {
        var next = snapshot()
        guard let food = next.customFoods.first(where: { $0.id == id }) else { return }
        next.customFoods.removeAll { $0.id == id }
        next.deletedCustomFoods[id] = LedgerCoding.truncatedToMilliseconds(max(date, food.updatedAt))
        try commit(next)
    }

    static func validated(_ food: LedgerFood) throws -> LedgerFood {
        guard LedgerFood.idPrefixes.contains(where: { food.id.hasPrefix($0) && food.id.count > $0.count }) else {
            throw LedgerFoodError.invalidFood("\(food.id) is not a custom: or off: id")
        }
        guard !food.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LedgerFoodError.invalidFood("\(food.id) has no name")
        }
        guard isValid(food.nutrients) else { throw LedgerFoodError.invalidFood("\(food.id) has invalid nutrients") }
        guard food.portions.allSatisfy({ !$0.label.isEmpty && $0.grams.isFinite && $0.grams > 0 }) else {
            throw LedgerFoodError.invalidFood("\(food.id) has an invalid portion")
        }
        var food = food
        food.createdAt = LedgerCoding.truncatedToMilliseconds(food.createdAt)
        food.updatedAt = LedgerCoding.truncatedToMilliseconds(food.updatedAt)
        return food
    }

    static func isValid(_ profile: NutrientProfile) -> Bool {
        profile.values.values.allSatisfy { $0.isFinite && $0 >= 0 }
    }
}
