import Foundation
import XCTest
import BakerNutrition
@testable import BakerLedger

/// Schema 1 stored `nameAr` and `nameEn` on meals and items; schema 2 keeps one `name`;
/// schema 3 adds training; schema 4 renames items' `ingredientId` to `foodId` and adds custom
/// foods; schema 5 adds the optional `perceived` record on analysed items.
final class LedgerMigrationTests: XCTestCase {
    /// A schema 1 document as the previous release wrote it.
    private func v1Document(mealNameEn: String = "Chicken machboos", itemNameEn: String = "Cooked basmati rice") -> String {
        #"""
        {"deletedMeals":{},"meals":[{"confidence":0.88,"createdAt":"2026-10-10T07:45:06.112Z","day":"2026-10-10",\#
        "dishSlug":"chicken-machboos","id":"meal-1","items":[{"confidence":0.88,"grams":230,\#
        "gramsSource":"portion_calibrations:portion-dish-chicken-machboos-medium","id":"meal-1-item-1",\#
        "ingredientId":"seed:basmati-rice-cooked","nameAr":"rice-ar","nameEn":"\#(itemNameEn)",\#
        "per100g":{"calories":130,"carbs":28.2,"fat":0.3,"protein":2.4},"portionBucket":"medium",\#
        "totals":{"calories":299,"carbs":64.9,"fat":0.7,"protein":5.5}}],"mealType":"lunch",\#
        "nameAr":"machboos-ar","nameEn":"\#(mealNameEn)","portionDescription":"418 g",\#
        "provenance":{"calculator":"device","catalogVersions":{"nutrition_data_version":"nutrition-seed-v0.4.0",\#
        "portion_model_version":"portion-buckets-v0.4.0","prompt_schema_version":"scan-perception-v0.1.0"},\#
        "perceptionModel":"chatgpt/gpt-test"},"source":"ai","totals":{"calories":595,"carbs":69.9,"fat":13.6,"protein":43.5},\#
        "updatedAt":"2026-10-10T08:00:00.000Z"}],"preferences":{"theme":"dark"},"schemaVersion":1}
        """#
    }

    private func openV1Ledger(_ document: String) async throws -> LedgerDocument {
        let directory = try temporaryDirectory()
        try Data(document.utf8).write(to: directory.appendingPathComponent("ledger.json"))
        return try await LedgerStore(directory: directory).snapshot()
    }

    func testV1DocumentKeepsTheEnglishNames() async throws {
        let document = try await openV1Ledger(v1Document())
        XCTAssertEqual(document.schemaVersion, LedgerDocument.currentSchemaVersion)
        XCTAssertEqual(document.meals.first?.provenance.perceptionModel, "chatgpt/gpt-test")
        XCTAssertEqual(document.meals.map(\.name), ["Chicken machboos"])
        XCTAssertEqual(document.meals.first?.items.map(\.foodId), ["seed:basmati-rice-cooked"])
        XCTAssertEqual(document.customFoods, [])
        XCTAssertEqual(document.meals.first?.items.map(\.name), ["Cooked basmati rice"])
        XCTAssertEqual(document.meals.first?.totals, NutritionValues(calories: 595, protein: 43.5, carbs: 69.9, fat: 13.6))
        XCTAssertEqual(document.preferences, ["theme": "dark"])
    }

    func testV1EmptyEnglishNameFallsBackToTheArabicName() async throws {
        let document = try await openV1Ledger(v1Document(mealNameEn: "", itemNameEn: "  "))
        XCTAssertEqual(document.meals.map(\.name), ["machboos-ar"])
        XCTAssertEqual(document.meals.first?.items.map(\.name), ["rice-ar"])
    }

    func testMigratedLedgerIsRewrittenAsCurrentOnTheNextSave() async throws {
        let directory = try temporaryDirectory()
        try Data(v1Document().utf8).write(to: directory.appendingPathComponent("ledger.json"))
        let store = try LedgerStore(directory: directory)
        try await store.setPreference("units", to: "metric")

        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("ledger.json"))) as? [String: Any]
        XCTAssertEqual(written?["schemaVersion"] as? Int, LedgerDocument.currentSchemaVersion)
        let reopened = try await LedgerStore(directory: directory).snapshot()
        XCTAssertEqual(reopened.meals.map(\.name), ["Chicken machboos"])
    }

    func testV1ArchivesImport() async throws {
        for (format, entry) in [("baker-ledger-export", "baker-ledger.json"), ("sorati-ledger-export", "sorati-ledger.json")] {
            let manifest = #"{"format":"\#(format)","formatVersion":1,"exportedAt":"2026-10-10T00:00:00.000Z","document":\#(v1Document(mealNameEn: " "))}"#
            let url = try temporaryDirectory().appendingPathComponent("v1.bakerbackup")
            try StoredZip.write(to: url, entries: [{ StoredZip.Entry(name: entry, data: Data(manifest.utf8)) }])

            let local = try LedgerStore(directory: try temporaryDirectory())
            let summary = try await local.importArchive(at: url)
            XCTAssertEqual(summary.mealsAdded, 1, format)
            let meal = await local.meal(id: "meal-1")
            XCTAssertEqual(meal?.name, "machboos-ar", format)
            XCTAssertEqual(meal?.items.map(\.name), ["Cooked basmati rice"], format)
        }
    }

    func testCurrentSchemaEncodesASingleName() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        try await store.save(sampleMeal())
        let json = String(decoding: try LedgerCoding.encoder().encode(await store.snapshot()), as: UTF8.self)
        XCTAssertTrue(json.contains(#""schemaVersion":\#(LedgerDocument.currentSchemaVersion)"#))
        XCTAssertTrue(json.contains(#""name":"Chicken machboos""#))
        XCTAssertTrue(json.contains(#""name":"Cooked basmati rice""#))
        XCTAssertFalse(json.contains("nameAr"))
        XCTAssertFalse(json.contains("nameEn"))
    }

    // MARK: v2 → current

    /// A schema 2 document as the English-only release wrote it.
    private let v2Document = #"""
    {"deletedMeals":{"gone":"2026-10-09T00:00:00.000Z"},"meals":[{"confidence":0.88,"createdAt":"2026-10-10T07:45:06.112Z",\#
    "day":"2026-10-10","dishSlug":"chicken-machboos","id":"meal-1","items":[{"confidence":0.88,"grams":230,\#
    "gramsSource":"portion_calibrations:portion-dish-chicken-machboos-medium","id":"meal-1-item-1",\#
    "ingredientId":"seed:basmati-rice-cooked","name":"Cooked basmati rice",\#
    "per100g":{"calories":130,"carbs":28.2,"fat":0.3,"protein":2.4},"portionBucket":"medium",\#
    "totals":{"calories":299,"carbs":64.9,"fat":0.7,"protein":5.5}},{"grams":40,"gramsSource":"user","id":"meal-1-item-2",\#
    "name":"Sauce","per100g":{"calories":50,"carbs":5,"fat":3,"protein":1},"totals":{"calories":20,"carbs":2,"fat":1.2,"protein":0.4}}],\#
    "mealType":"lunch","name":"Chicken machboos","portionDescription":"418 g",\#
    "provenance":{"calculator":"device","catalogVersions":{"nutrition_data_version":"nutrition-seed-v0.5.0",\#
    "portion_model_version":"portion-buckets-v0.4.0","prompt_schema_version":"scan-perception-v0.1.0"}},\#
    "source":"ai","totals":{"calories":319,"carbs":66.9,"fat":1.9,"protein":5.9},\#
    "updatedAt":"2026-10-10T08:00:00.000Z"}],"preferences":{"theme":"dark"},"profile":null,"schemaVersion":2}
    """#

    func testV2ItemsKeepTheirIngredientIdAsFoodId() async throws {
        let directory = try temporaryDirectory()
        try Data(v2Document.utf8).write(to: directory.appendingPathComponent("ledger.json"))
        let document = try await LedgerStore(directory: directory).snapshot()
        XCTAssertEqual(document.schemaVersion, LedgerDocument.currentSchemaVersion)
        let items = try XCTUnwrap(document.meals.first?.items)
        XCTAssertEqual(items.map(\.foodId), ["seed:basmati-rice-cooked", nil])
        XCTAssertEqual(items.first?.per100g, NutritionValues(calories: 130, protein: 2.4, carbs: 28.2, fat: 0.3))
        XCTAssertNil(items.first?.servingLabel)
        XCTAssertNil(items.first?.nutrientsPer100g)
        XCTAssertEqual(document.customFoods, [])
        XCTAssertNotNil(document.deletedMeals["gone"])
        XCTAssertEqual(document.preferences, ["theme": "dark"])
        XCTAssertEqual(document.training, TrainingState())
    }

    func testV1MigratesThroughEveryStep() throws {
        let data = try LedgerMigration.upgradingDocument(Data(v1Document().utf8), from: 1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["schemaVersion"] as? Int, LedgerDocument.currentSchemaVersion)
        let item = try XCTUnwrap(((object["meals"] as? [[String: Any]])?.first?["items"] as? [[String: Any]])?.first)
        XCTAssertEqual(item["foodId"] as? String, "seed:basmati-rice-cooked")
        XCTAssertNil(item["ingredientId"])
        XCTAssertNil(item["nameEn"])
        XCTAssertEqual(item["name"] as? String, "Cooked basmati rice")
        XCTAssertEqual((object["customFoods"] as? [Any])?.count, 0)
        XCTAssertNotNil(object["training"] as? [String: Any])
    }

    func testV2ArchivesImport() async throws {
        let manifest = #"{"format":"baker-ledger-export","formatVersion":1,"exportedAt":"2026-10-10T00:00:00.000Z","document":\#(v2Document)}"#
        let url = try temporaryDirectory().appendingPathComponent("v2.bakerbackup")
        try StoredZip.write(to: url, entries: [{ StoredZip.Entry(name: "baker-ledger.json", data: Data(manifest.utf8)) }])

        let local = try LedgerStore(directory: try temporaryDirectory())
        let summary = try await local.importArchive(at: url)
        XCTAssertEqual(summary.mealsAdded, 1)
        XCTAssertEqual(summary.customFoodsAdded, 0)
        let meal = await local.meal(id: "meal-1")
        XCTAssertEqual(meal?.items.map(\.foodId), ["seed:basmati-rice-cooked", nil])
        let training = await local.training()
        XCTAssertEqual(training, TrainingState())
    }

    // MARK: v3 (training) → current

    private func sampleTraining() -> TrainingState {
        let exercise = TrainingExercise(id: "custom", name: "Custom press", category: "Chest", equipment: "Machine", mode: .weighted)
        let movement = TrainingMovement(exercise: exercise, sets: [TrainingSet(weightKg: 20, reps: 8, completed: true)])
        let start = Date(timeIntervalSince1970: 1000)
        let workout = TrainingWorkout(id: "saved", name: "Workout", startedAt: start, endedAt: start.addingTimeInterval(60), movements: [movement])
        return TrainingState(exercises: [exercise], routines: [TrainingRoutine(name: "Plan", movements: [movement])], workouts: [workout])
    }

    /// A schema 3 document as the workout release wrote it: training, `ingredientId`, no custom foods.
    private func v3Document(training: TrainingState) throws -> String {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(v2Document.utf8)) as? [String: Any])
        object["schemaVersion"] = 3
        object["training"] = try JSONSerialization.jsonObject(with: LedgerCoding.encoder().encode(training))
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    func testV3TrainingDiaryKeepsItsWorkoutsAndGainsFoodIds() async throws {
        // Round-trip once so dates carry the stored (millisecond) precision.
        let training = try LedgerCoding.decoder().decode(TrainingState.self, from: LedgerCoding.encoder().encode(sampleTraining()))
        let directory = try temporaryDirectory()
        try Data(try v3Document(training: training).utf8).write(to: directory.appendingPathComponent("ledger.json"))
        let document = try await LedgerStore(directory: directory).snapshot()
        XCTAssertEqual(document.schemaVersion, LedgerDocument.currentSchemaVersion)
        XCTAssertEqual(document.training, training)
        XCTAssertEqual(document.meals.first?.items.map(\.foodId), ["seed:basmati-rice-cooked", nil])
        XCTAssertEqual(document.meals.first?.items.map(\.perceived), [nil, nil])
        XCTAssertEqual(document.customFoods, [])
    }

    func testV3ArchivesImportTrainingAndMeals() async throws {
        let training = sampleTraining()
        let manifest = #"{"format":"baker-ledger-export","formatVersion":1,"exportedAt":"2026-10-10T00:00:00.000Z","document":\#(try v3Document(training: training))}"#
        let url = try temporaryDirectory().appendingPathComponent("v3.bakerbackup")
        try StoredZip.write(to: url, entries: [{ StoredZip.Entry(name: "baker-ledger.json", data: Data(manifest.utf8)) }])

        let local = try LedgerStore(directory: try temporaryDirectory())
        let summary = try await local.importArchive(at: url)
        XCTAssertEqual(summary.mealsAdded, 1)
        XCTAssertEqual(summary.customFoodsAdded, 0)
        let meal = await local.meal(id: "meal-1")
        XCTAssertEqual(meal?.items.map(\.foodId), ["seed:basmati-rice-cooked", nil])
        let imported = await local.training()
        XCTAssertEqual(imported.workouts.map(\.id), ["saved"])
        XCTAssertEqual(imported.exercises.map(\.id), ["custom"])
        XCTAssertEqual(imported.routines.count, 1)
    }

    func testCurrentArchiveCarriesTrainingAndCustomFoods() async throws {
        let source = try LedgerStore(directory: try temporaryDirectory())
        try await source.saveTraining(sampleTraining())
        let food = LedgerFood(id: "custom:granola", name: "Granola", source: .labelScan,
                              nutrients: NutrientProfile([.energy: 450, .protein: 10, .carbs: 60, .fat: 18]),
                              createdAt: date("2026-10-10T00:00:00.000Z"), updatedAt: date("2026-10-10T00:00:00.000Z"))
        _ = try await source.upsertCustomFood(food)
        let url = try temporaryDirectory().appendingPathComponent("current.bakerbackup")
        try await source.export(to: url)

        let local = try LedgerStore(directory: try temporaryDirectory())
        let summary = try await local.importArchive(at: url)
        XCTAssertEqual(summary.customFoodsAdded, 1)
        let foods = await local.customFoods()
        XCTAssertEqual(foods.map(\.id), ["custom:granola"])
        let imported = await local.training()
        XCTAssertEqual(imported.workouts.map(\.id), ["saved"])
    }

    func testV3RoundTripsServingsAndNutrientProfiles() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        var meal = sampleMeal()
        meal.items[0].foodId = "fdc:168878"
        meal.items[0].servingLabel = "1 cup"
        meal.items[0].servingQuantity = 1.5
        meal.items[0].nutrientsPer100g = NutrientProfile([.energy: 130, .protein: 2.4, .carbs: 28.2, .fat: 0.3, .sodium: 1, .fiber: 0.4])
        meal.items[0].nutrients = LedgerMealItem.nutrients(per100g: meal.items[0].nutrientsPer100g!, grams: 230)
        try await store.save(meal)

        let json = String(decoding: try Data(contentsOf: directory.appendingPathComponent("ledger.json")), as: UTF8.self)
        XCTAssertTrue(json.contains(#""foodId":"fdc:168878""#))
        XCTAssertTrue(json.contains(#""sodium_mg":1"#))
        XCTAssertFalse(json.contains("ingredientId"))
        let reopened = try await LedgerStore(directory: directory).meal(id: meal.id)
        XCTAssertEqual(reopened, meal)
        XCTAssertEqual(reopened?.items[0].nutrients?[.sodium], 2.3)
    }

    // MARK: v4 → v5

    /// Food-bank builds before the workout merge wrote v4 without `training`; it still opens.
    func testV4DocumentReadsWithoutPerception() async throws {
        let v4 = v2Document.replacingOccurrences(of: #""schemaVersion":2"#, with: #""schemaVersion":4"#)
            .replacingOccurrences(of: "ingredientId", with: "foodId")
            .replacingOccurrences(of: #""profile":null"#, with: #""profile":null,"customFoods":[]"#)
        let directory = try temporaryDirectory()
        try Data(v4.utf8).write(to: directory.appendingPathComponent("ledger.json"))
        let document = try await LedgerStore(directory: directory).snapshot()
        XCTAssertEqual(document.schemaVersion, LedgerDocument.currentSchemaVersion)
        XCTAssertEqual(document.training, TrainingState())
        let items = try XCTUnwrap(document.meals.first?.items)
        XCTAssertEqual(items.map(\.foodId), ["seed:basmati-rice-cooked", nil])
        XCTAssertEqual(items.map(\.perceived), [nil, nil])
        XCTAssertEqual(items.first?.portionBucket, "medium")
        XCTAssertEqual(document.meals.first?.dishSlug, "chicken-machboos")
    }

    func testPerceivedItemRoundTrips() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        var meal = sampleMeal()
        meal.items[0].perceived = PerceivedItem(description: "basmati rice, cooked", grams: 250, household: "1.5 cup", confidence: 0.7)
        try await store.save(meal)
        var edited = meal
        edited.items[0] = meal.items[0].reweighed(grams: 180)
        let corrected = try await store.save(edited)
        XCTAssertEqual(corrected.items[0].perceived, meal.items[0].perceived, "the model's estimate survives a correction")
        XCTAssertEqual(corrected.items[0].grams, 180)
        let json = String(decoding: try LedgerCoding.encoder().encode(await store.snapshot()), as: UTF8.self)
        XCTAssertTrue(json.contains(#""perceived":{"#))
    }
}
