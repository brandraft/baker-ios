import Foundation
import XCTest
import BakerNutrition
@testable import BakerLedger

final class LedgerCustomFoodTests: XCTestCase {
    private func food(id: String = "off:5000112637922", name: String = "Cola", barcode: String? = "5000112637922",
                      updatedAt: String = "2026-10-10T08:00:00.000Z", kcal: Double = 42) -> LedgerFood {
        LedgerFood(id: id, name: name, brand: "Brand", barcode: barcode, source: .openFoodFacts,
                   nutrients: NutrientProfile([.energy: kcal, .carbs: 10.6, .sugars: 10.6, .sodium: 10]),
                   portions: [FoodPortion(label: "1 can", grams: 330)],
                   createdAt: date("2026-10-10T07:00:00.000Z"), updatedAt: date(updatedAt))
    }

    func testUpsertListsAndFindsByBarcode() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        try await store.upsertCustomFood(food())
        try await store.upsertCustomFood(food(id: "custom:1", name: "Aunt's soup", barcode: nil))
        var edited = food(name: "Cola zero", updatedAt: "2026-10-11T08:00:00.000Z", kcal: 0.4)
        edited.createdAt = date("2026-10-11T08:00:00.000Z")
        let saved = try await store.upsertCustomFood(edited)

        XCTAssertEqual(saved.createdAt, date("2026-10-10T07:00:00.000Z"), "an edit keeps the creation date")
        let foods = await store.customFoods()
        XCTAssertEqual(foods.map(\.name), ["Aunt's soup", "Cola zero"])
        let byBarcode = await store.customFood(barcode: "5000112637922")
        XCTAssertEqual(byBarcode?.nutrients[.energy], 0.4)
        let reopened = try await LedgerStore(directory: directory).customFood(id: "custom:1")
        XCTAssertEqual(reopened?.name, "Aunt's soup")
    }

    func testDeletionSurvivesReopeningAndImportsInBothDirections() async throws {
        let directory = try temporaryDirectory()
        let local = try LedgerStore(directory: directory)
        let savedFood = food()
        try await local.upsertCustomFood(savedFood)
        var meal = sampleMeal()
        meal.items[0].foodId = savedFood.id
        try await local.save(meal)
        let before = await local.snapshot().meals
        let oldBackup = try temporaryDirectory().appendingPathComponent("before.bakerbackup")
        try await local.export(to: oldBackup)
        try await local.deleteCustomFood(id: savedFood.id, at: date("2026-10-12T08:00:00.000Z"))
        try await local.deleteCustomFood(id: savedFood.id)
        _ = try await local.importArchive(at: oldBackup)
        let reopened = try LedgerStore(directory: directory)
        let foods = await reopened.customFoods()
        XCTAssertTrue(foods.isEmpty)
        let after = await reopened.snapshot().meals
        XCTAssertEqual(after, before)
        let byBarcode = await reopened.customFood(barcode: savedFood.barcode!)
        XCTAssertNil(byBarcode)

        let deletionBackup = try temporaryDirectory().appendingPathComponent("after.bakerbackup")
        try await reopened.export(to: deletionBackup)
        let other = try LedgerStore(directory: try temporaryDirectory())
        _ = try await other.importArchive(at: oldBackup)
        _ = try await other.importArchive(at: deletionBackup)
        _ = try await other.importArchive(at: oldBackup)
        let importedFoods = await other.customFoods()
        XCTAssertTrue(importedFoods.isEmpty)

        // An explicit later save (e.g. rescanning the same barcode) wins over the deletion.
        let newer = food(updatedAt: "2026-10-13T08:00:00.000Z")
        try await other.upsertCustomFood(newer)
        _ = try await other.importArchive(at: deletionBackup)
        let restored = await other.customFood(id: newer.id)
        XCTAssertEqual(restored, newer)
    }

    func testVersionFiveMigrationAddsEmptyDeletionRecords() throws {
        var object = try JSONSerialization.jsonObject(with: LedgerCoding.encoder().encode(LedgerDocument(customFoods: [food()]))) as! [String: Any]
        object["schemaVersion"] = 5
        object.removeValue(forKey: "deletedCustomFoods")
        let migrated = try LedgerMigration.upgradingDocument(JSONSerialization.data(withJSONObject: object), from: 5)
        let document = try LedgerCoding.decoder().decode(LedgerDocument.self, from: migrated)
        XCTAssertEqual(document.customFoods, [food()])
        XCTAssertTrue(document.deletedCustomFoods.isEmpty)
        XCTAssertEqual(document.schemaVersion, LedgerDocument.currentSchemaVersion)
    }

    func testRejectsInvalidFoods() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        var invalid = [food(id: "fdc:1"), food(id: "custom:"), food(name: " ")]
        var negative = food()
        negative.nutrients[.fat] = -1
        var zeroPortion = food()
        zeroPortion.portions = [FoodPortion(label: "1 can", grams: 0)]
        invalid += [negative, zeroPortion]
        for candidate in invalid {
            do {
                try await store.upsertCustomFood(candidate)
                XCTFail("saved \(candidate)")
            } catch is LedgerFoodError {}
        }
        let foods = await store.customFoods()
        XCTAssertEqual(foods, [])
    }

    func testBackupsCarryCustomFoodsAndNewerEditsWin() async throws {
        let exporter = try LedgerStore(directory: try temporaryDirectory())
        try await exporter.upsertCustomFood(food(updatedAt: "2026-10-12T08:00:00.000Z", kcal: 1))
        try await exporter.upsertCustomFood(food(id: "custom:old-there", name: "Old there", barcode: nil))
        try await exporter.upsertCustomFood(food(id: "custom:new", name: "New", barcode: nil))
        let archive = try temporaryDirectory().appendingPathComponent("foods.bakerbackup")
        try await exporter.export(to: archive)

        let local = try LedgerStore(directory: try temporaryDirectory())
        try await local.upsertCustomFood(food(updatedAt: "2026-10-11T08:00:00.000Z", kcal: 2))
        try await local.upsertCustomFood(food(id: "custom:old-there", name: "Newer here", barcode: nil, updatedAt: "2026-10-13T08:00:00.000Z"))
        let summary = try await local.importArchive(at: archive)

        XCTAssertEqual(summary.customFoodsAdded, 1)
        XCTAssertEqual(summary.customFoodsUpdated, 1)
        let cola = await local.customFood(id: "off:5000112637922")
        XCTAssertEqual(cola?.nutrients[.energy], 1)
        let kept = await local.customFood(id: "custom:old-there")
        XCTAssertEqual(kept?.name, "Newer here")
        let added = await local.customFood(id: "custom:new")
        XCTAssertNotNil(added)
    }

    func testInvalidCustomFoodInArchiveLeavesTheDiaryUnchanged() async throws {
        let local = try LedgerStore(directory: try temporaryDirectory())
        try await local.save(sampleMeal())
        let before = await local.snapshot()
        var document = LedgerDocument(customFoods: [food(id: "fdc:9")])
        document.meals = [sampleMeal(id: "meal-2")]
        let manifest = LedgerArchive.Manifest(format: LedgerArchive.format, formatVersion: 1,
                                              exportedAt: date("2026-10-10T00:00:00.000Z"), document: document)
        let url = try temporaryDirectory().appendingPathComponent("bad.bakerbackup")
        let data = try LedgerCoding.encoder().encode(manifest)
        try StoredZip.write(to: url, entries: [{ StoredZip.Entry(name: "baker-ledger.json", data: data) }])
        do {
            try await local.importArchive(at: url)
            XCTFail("imported an invalid custom food")
        } catch LedgerArchiveError.invalidContent {}
        let after = await local.snapshot()
        XCTAssertEqual(after, before)
    }

    func testCorrectionScalesStoredNutrientsAndServing() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        var meal = sampleMeal()
        meal.source = "manual"
        let per100 = NutrientProfile([.energy: 130, .protein: 2.4, .carbs: 28.2, .fat: 0.3, .potassium: 35, .iron: 0.2])
        meal.items[0].servingLabel = "1 cup"
        meal.items[0].servingQuantity = 1
        meal.items[0].grams = 158
        meal.items[0].nutrientsPer100g = per100
        meal.items[0].nutrients = LedgerMealItem.nutrients(per100g: per100, grams: 158)
        try await store.save(meal)

        let item = meal.items[0].reweighed(grams: 316)
        XCTAssertEqual(item.servingLabel, "1 cup")
        XCTAssertEqual(item.servingQuantity, 2)
        XCTAssertEqual(item.nutrients?[.potassium], 110.6)
        XCTAssertEqual(item.nutrients?[.iron], 0.632)
        XCTAssertEqual(item.totals, NutritionValues(calories: 411, protein: 7.6, carbs: 89.1, fat: 0.9))
        XCTAssertEqual(LedgerMeal.totals(of: [item]), item.totals)
    }
}
