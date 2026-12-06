import Foundation
import BakerNutrition
@testable import BakerLedger

func temporaryDirectory(_ name: String = UUID().uuidString) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("baker-ledger-tests/\(name)", isDirectory: true)
    try? FileManager.default.removeItem(at: url)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func date(_ iso: String) -> Date {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: iso)!
}

func sampleMeal(id: String = "meal-1", day: String = "2026-10-10", updatedAt: String = "2026-10-10T08:00:00.000Z",
                photo: LedgerPhoto? = nil, calories: Double = 595) -> LedgerMeal {
    LedgerMeal(
        id: id,
        day: day,
        createdAt: date("2026-10-10T07:45:06.112Z"),
        updatedAt: date(updatedAt),
        mealType: "lunch",
        source: "ai",
        name: "Chicken machboos",
        dishSlug: "chicken-machboos",
        portionDescription: "418 g",
        confidence: 0.88,
        totals: NutritionValues(calories: calories, protein: 43.5, carbs: 69.9, fat: 13.6),
        items: [
            LedgerMealItem(id: "\(id)-item-1", foodId: "seed:basmati-rice-cooked", name: "Cooked basmati rice", portionBucket: "medium", grams: 230,
                           gramsSource: "portion_calibrations:portion-dish-chicken-machboos-medium",
                           per100g: NutritionValues(calories: 130, protein: 2.4, carbs: 28.2, fat: 0.3),
                           totals: NutritionValues(calories: 299, protein: 5.5, carbs: 64.9, fat: 0.7), confidence: 0.88),
        ],
        photo: photo,
        provenance: LedgerProvenance(
            calculator: .device,
            catalogVersions: CatalogVersions(nutritionDataVersion: "nutrition-seed-v0.4.0",
                                             portionModelVersion: "portion-buckets-v0.4.0",
                                             promptSchemaVersion: "scan-perception-v0.1.0"),
            perceptionModel: "gpt-test"
        )
    )
}

func sampleProfile(name: String = "Sara", updatedAt: String = "2026-10-01T00:00:00.000Z") -> LedgerProfile {
    LedgerProfile(name: name, gender: "female", birthYear: 1994, heightCm: 163, weightKg: 61, activityLevel: "moderate",
                  goal: "maintain", calorieGoal: 1900, proteinGoal: 110, carbsGoal: 210, fatGoal: 63,
                  onboardingComplete: true, updatedAt: date(updatedAt))
}

let jpegBytes = Data([0xFF, 0xD8, 0xFF, 0xE0] + Array(repeating: 0x42, count: 300) + [0xFF, 0xD9])
