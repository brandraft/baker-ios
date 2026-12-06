import Foundation
import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

/// `Fixtures/scan-totals.json` pins the deterministic analysed-meal path over the real bank:
/// description → first match → grams → per-item and meal totals. The dev fixtures and the
/// Today fixture meal must agree with it.
final class ScanFixtureTests: XCTestCase {
    func testScreenshotDatesShareOneAnchor() throws {
        let reference = SwiftUIDevFixtures.referenceDate
        XCTAssertEqual(ScanDevFixtures.photoAnalysis().createdAt, reference)
        XCTAssertEqual(ScanDevFixtures.describeAnalysis().createdAt, reference)
        let training = TrainingLogic.fixture(at: reference)
        let record = try XCTUnwrap(training.workouts.first)
        XCTAssertEqual(record.endedAt, reference.addingTimeInterval(-7 * 86400))
        XCTAssertEqual(record.startedAt, reference.addingTimeInterval(-7 * 86400 - 2800))
        XCTAssertEqual(training.active?.startedAt, reference.addingTimeInterval(-728))
    }

    private struct Fixture: Decodable {
        struct Meal: Decodable {
            var fixture: String
            var items: [Item]
            var totals: NutritionValues
        }
        struct Item: Decodable {
            var description: String
            var grams: Double
            var foodId: String?
            var totals: NutritionValues?
        }
        var meals: [Meal]
    }

    private static let bank = try! FoodBank.loadBundled()

    private func fixture() throws -> Fixture {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "scan-totals", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testItemsMatchAndComputeThePinnedTotals() throws {
        let library = FoodLibrary(bank: Self.bank)
        for meal in try fixture().meals {
            let perceived = meal.items.map { PerceivedItem(description: $0.description, grams: $0.grams) }
            let reviewed = ScanReviewMatcher.items(for: perceived, library: library)
            for (item, row) in zip(meal.items, reviewed) {
                XCTAssertEqual(row.selection?.food.id, item.foodId, item.description)
                XCTAssertEqual(row.selection?.grams, item.foodId == nil ? nil : item.grams, item.description)
                XCTAssertEqual(row.selection?.totals, item.totals, item.description)
            }
            XCTAssertEqual(ScanReviewModel.totals(of: reviewed), meal.totals, meal.fixture)
        }
    }

    func testDevFixturesAreThePinnedItems() throws {
        let meals = try fixture().meals
        XCTAssertEqual(ScanDevFixtures.photoItems.map(\.description), meals[0].items.map(\.description))
        XCTAssertEqual(ScanDevFixtures.photoItems.map(\.grams), meals[0].items.map(\.grams))
        XCTAssertEqual(ScanDevFixtures.describeItems.map(\.description), meals[1].items.map(\.description))
        XCTAssertEqual(ScanDevFixtures.describeItems.map(\.grams), meals[1].items.map(\.grams))

        // The Today fixture meal is the photo fixture as saved.
        let saved = SwiftUIDevFixtures.mealItems
        XCTAssertEqual(saved.map(\.ingredientId), meals[0].items.map(\.foodId))
        XCTAssertEqual(saved.map(\.grams), meals[0].items.map(\.grams))
        XCTAssertEqual(saved.map { LocalLedgerMapping.values($0.totals) }, meals[0].items.map(\.totals))
        for item in saved {
            let food = try XCTUnwrap(Self.bank.food(id: item.ingredientId ?? ""))
            XCTAssertEqual(item.displayName, food.name)
            XCTAssertEqual(LocalLedgerMapping.values(item.per100g), food.per100g)
        }
        let meal = SwiftUIDevFixtures.meals[0]
        XCTAssertEqual(LocalLedgerMapping.values(meal.totals), meals[0].totals)
        XCTAssertEqual(meal.name, "Chicken, rice")
    }
}
