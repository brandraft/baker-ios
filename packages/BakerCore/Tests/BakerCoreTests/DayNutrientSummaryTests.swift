import XCTest
import BakerNutrition
import BakerLedger
@testable import BakerCore

final class DayNutrientSummaryTests: XCTestCase {
    private let macros = NutritionValues(calories: 80, protein: 2, carbs: 12, fat: 3)

    private func meal(_ profiles: [NutrientProfile?], savedTotals: NutritionValues? = nil) -> Meal {
        let totals = savedTotals ?? macros
        let items = profiles.enumerated().map { index, profile in
            LedgerMealItem(id: String(index), foodId: nil, name: "Food", portionBucket: nil, grams: 40,
                           gramsSource: "manual", per100g: .zero, totals: totals,
                           nutrientsPer100g: NutrientProfile([.fiber: 99]), nutrients: profile)
        }
        let stored = LedgerMeal(id: "meal", day: "2026-09-28", createdAt: .distantPast, updatedAt: .distantPast,
                                mealType: "lunch", source: "manual", name: "Meal", totals: totals, items: items,
                                provenance: .init(calculator: .device))
        return LocalLedgerMapping.meal(stored, photoURL: nil)
    }

    func testLegacyItemsAndQuickAddsEachContributeFourKnownValues() {
        for meal in [meal([nil]), meal([])] {
            let summary = DayNutrientSummary(meals: [meal])
            XCTAssertEqual(summary.entries, 1)
            for key in NutrientKey.allCases {
                let expected = meal.totals.macroProfile[key]
                XCTAssertEqual(summary.row(key).amount, expected)
                XCTAssertEqual(summary.row(key).state, expected == nil ? .unknown : .complete)
            }
        }
    }

    func testConsumedProfilesCountMissingKeysPartialValuesAndKnownZero() {
        let current = meal([NutrientProfile([.fiber: 1.5, .iron: 0]), NutrientProfile([.fiber: 2.25]), NutrientProfile()])
        let summary = DayNutrientSummary(meals: [current, meal([nil]), meal([])])
        XCTAssertEqual(summary.entries, 5)
        let fiber = summary.row(.fiber)
        XCTAssertEqual(fiber.amount, 3.75)  // stored in full; shown as 3.8 g
        XCTAssertEqual(fiber.known, 2)
        XCTAssertEqual(fiber.total, 5)
        XCTAssertEqual(fiber.state, .partial)
        XCTAssertEqual(fiber.fraction(.init()), "2/5")
        XCTAssertEqual(fiber.spokenValue(.init(), l10n: .init()), "3.8 g, known for 2 of 5 foods")
        XCTAssertEqual(summary.row(.iron).value(.init()), "0 mg")
        XCTAssertEqual(summary.row(.iron).known, 1)
        XCTAssertNil(summary.row(.caffeine).amount)
        XCTAssertEqual(summary.row(.caffeine).value(.init()), "—")
        XCTAssertEqual(summary.row(.energy).amount, 240)
        XCTAssertEqual(summary.row(.energy).known, 2)
        let sparse = DayNutrientSummary(meals: [current])
        XCTAssertNil(sparse.row(.energy).amount)
        XCTAssertEqual(sparse.logged, current.totals)
    }

    func testEmptyDayAndGroups() {
        let summary = DayNutrientSummary(meals: [])
        XCTAssertEqual(summary.entries, 0)
        XCTAssertTrue(NutrientKey.allCases.allSatisfy { summary.row($0).state == .unknown })
        XCTAssertEqual(DayNutrientGroup.allCases.flatMap(\.nutrients), NutrientKey.allCases)
    }

    func testRoundedMealTotalsMatchToday() {
        let profile = NutrientProfile([.energy: 105.4, .protein: 3.74, .carbs: 16.39, .fat: 3.69])
        let rounded = LedgerMealItem.totals(per100g: profile.nutritionValues, grams: 100)
        let first = meal([profile], savedTotals: rounded)
        var second = first
        second.id = "second"
        let meals = [first, second]
        let today = TodaySurfaceComposer.dailyLog(
            DailyLog(id: "day", userId: "user", date: "2026-09-28", totals: first.totals, scanCount: 0),
            reflecting: meals)
        let summary = DayNutrientSummary(meals: meals)
        XCTAssertEqual(summary.row(.energy).amount, 210)
        for (key, amount) in today.totals.macroProfile.values {
            XCTAssertEqual(summary.row(key).amount, amount)
            XCTAssertEqual(summary.row(key).state, .complete)
            XCTAssertNil(summary.row(key).fraction(.init()))
        }
        XCTAssertEqual(summary.row(.protein).value(.init()), "7.4 g")
        XCTAssertEqual(summary.row(.carbs).value(.init()), "33 g")
    }

    func testAllNutrientNamesResolve() {
        for nutrient in NutrientKey.allCases {
            let key = "nutrient.\(nutrient.rawValue)"
            XCTAssertNotEqual(BakerLocalization().text(key), key)
        }
    }
}
