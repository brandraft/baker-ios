import Foundation
import XCTest
import BakerNutrition
@testable import BakerLedger

final class LedgerCorrectionTests: XCTestCase {
    private func twoItemMeal() -> LedgerMeal {
        var meal = sampleMeal()
        meal.items.append(LedgerMealItem(
            id: "meal-1-item-2", foodId: "seed:chicken-thigh-cooked", name: "Chicken",
            portionBucket: "medium", grams: 140, gramsSource: "portion_calibrations:test",
            per100g: NutritionValues(calories: 209, protein: 25.9, carbs: 0, fat: 10.9),
            totals: NutritionValues(calories: 293, protein: 36.3, carbs: 0, fat: 15.3)))
        meal.totals = NutritionValues(calories: 592, protein: 41.8, carbs: 64.9, fat: 16)
        meal.provenance.legacyRevision = "rev-1"
        return meal
    }

    func testSaveIfStoredIsRefusesAMealThatChangedSince() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        let original = try await store.save(twoItemMeal())
        var first = original
        first.name = "Lunch"
        let saved = try await store.save(first, ifStoredIs: original)
        XCTAssertNil(saved.provenance.legacyRevision, "an on-device edit clears the imported revision")
        var stale = original
        stale.name = "Dinner"
        do {
            try await store.save(stale, ifStoredIs: original)
            XCTFail("overwrote a meal that changed since it was read")
        } catch LedgerError.mealConflict {}
        let stored = await store.meal(id: original.id)
        XCTAssertEqual(stored, saved)
        do {
            try await store.save(original, ifStoredIs: sampleMeal(id: "gone"))
            XCTFail("saved against a meal that isn't stored")
        } catch LedgerError.mealConflict {}
    }

    func testRoundingMatchesJavaScript() {
        XCTAssertEqual(LedgerRounding.jsRound(2.5), 3)
        XCTAssertEqual(LedgerRounding.jsRound(-2.5), -2)
        // Number.EPSILON nudges binary halves such as 0.15 (0.1499…) up, as in ledger.mjs.
        XCTAssertEqual(LedgerRounding.roundTo(0.15, digits: 1), 0.2)
        XCTAssertEqual(LedgerRounding.sqliteRound(70.40000000000001, digits: 1), 70.4)
    }
}
