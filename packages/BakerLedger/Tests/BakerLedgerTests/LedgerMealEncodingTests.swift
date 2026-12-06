import Foundation
import XCTest
import BakerNutrition
@testable import BakerLedger

final class LedgerMealEncodingTests: XCTestCase {
    // A fixed seed keeps a failing sequence reproducible.
    private struct Generator: RandomNumberGenerator {
        var state: UInt64 = 0xFEE1
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    private func assertCanonical(_ store: LedgerStore, file: StaticString = #filePath, line: UInt = #line) async throws {
        let expected = try LedgerCoding.encoder().encode(await store.snapshot())
        let actual = try Data(contentsOf: store.directory.appendingPathComponent("ledger.json"))
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    func testRandomizedDocumentsAndEditsMatchWholeEncoder() throws {
        var random = Generator()
        var cache = LedgerMealEncoding()
        let template = sampleMeal()
        let names = ["Crème brûlée", "𐐷 / 米", #"quote: ","meals":["#, "line\nbreak", "e\u{301}"]
        for trial in 0..<32 {
            var doc = LedgerDocument.empty
            doc.preferences = ["meals": names.randomElement(using: &random)!]
            doc.deletedRecipes = ["meals": template.updatedAt]
            doc.deletedMeals = ["old": template.updatedAt]
            doc.deletedCustomFoods = ["custom:old": template.createdAt]
            if Bool.random(using: &random) { doc.profile = sampleProfile() }
            let food = LedgerFood(id: "custom:test", name: names.randomElement(using: &random)!, source: .user,
                                  nutrients: NutrientProfile([.energy: 1]), createdAt: template.createdAt, updatedAt: template.updatedAt)
            doc.customFoods = [food]
            doc.recipes = [LedgerRecipe(name: "Soup", ingredients: [.init(name: food.name, grams: 5, per100g: .zero)],
                                        createdAt: template.createdAt, updatedAt: template.updatedAt)]
            let count = trial < 2 ? trial : Int.random(in: 0...25, using: &random)
            for index in 0..<count {
                var meal = template
                meal.id = "id-\(index)"
                meal.name = names.randomElement(using: &random)!
                meal.updatedAt.addTimeInterval(Double.random(in: -1000...1000, using: &random))
                meal.items[0].nutrients = NutrientProfile([.sodium: Double.random(in: 0...500, using: &random)])
                if Bool.random(using: &random) { meal.items = [] }
                doc.meals.append(meal)
            }
            XCTAssertEqual(try cache.encode(doc), try LedgerCoding.encoder().encode(doc))
            doc.meals.shuffle(using: &random)
            if !doc.meals.isEmpty { doc.meals[0].name += "/edited" }
            if doc.meals.count > 1 { doc.meals.removeLast() }
            XCTAssertEqual(try cache.encode(doc), try LedgerCoding.encoder().encode(doc))
        }
    }

    func testSpliceRequiresExactlyOneEmptyMealsArray() throws {
        var cache = LedgerMealEncoding()
        let meal = sampleMeal()
        var doc = LedgerDocument(meals: [meal])
        doc.deletedCustomFoods = [#","meals":[]"#: meal.updatedAt]
        let encoder = LedgerCoding.encoder()
        let canonical = try encoder.encode(doc)
        var envelope = doc
        envelope.meals = []
        XCTAssertEqual(try cache.splice(encoder.encode(envelope), document: doc), canonical)

        let single = Data(#"{"future":{},"meals":[]}"#.utf8)
        let expected = Data(#"{"future":{},"meals":["#.utf8) + (try encoder.encode(meal)) + Data("]}".utf8)
        XCTAssertEqual(try cache.splice(single, document: doc), expected)
        for ambiguous in [#"{"future":{"a":0,"meals":[]},"meals":[]}"#, #"{"future":0,"meals":[1]}"#] {
            XCTAssertEqual(try cache.splice(Data(ambiguous.utf8), document: doc), canonical)
            XCTAssertEqual(cache.cachedMealCount, 0)
            XCTAssertEqual(try cache.encode(doc), canonical)
            XCTAssertEqual(cache.cachedMealCount, 1)
        }
    }

    func testPopulatedDocumentCommitsUsingUniqueMealsMarker() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LedgerStore(directory: directory)
        let meal = sampleMeal()
        let date = meal.updatedAt
        let food = LedgerFood(id: "custom:oats", name: "Oats", source: .user,
                              nutrients: NutrientProfile([.energy: 390]), createdAt: date, updatedAt: date)
        let recipe = LedgerRecipe(name: "Porridge", ingredients: [.init(foodId: food.id, name: food.name,
                                  grams: 50, per100g: food.nutrients.nutritionValues)], createdAt: date, updatedAt: date)
        var profile = sampleProfile()
        profile.weightEntries = [.init(day: meal.day, kg: 61, updatedAt: date)]
        var doc = LedgerDocument(profile: profile, meals: [meal], deletedMeals: ["old-meal": date],
                                 preferences: ["theme": "dark"], customFoods: [food], recipes: [recipe])
        doc.deletedCustomFoods = ["custom:old": date]
        doc.deletedRecipes = ["recipe:old": date]
        let exercise = TrainingExercise(id: "press", name: "Press", category: "Chest", equipment: "Bar", mode: .weighted)
        let movement = TrainingMovement(exercise: exercise, sets: [TrainingSet(weightKg: 20, reps: 8, completed: true)])
        doc.training = TrainingState(exercises: [exercise], routines: [TrainingRoutine(name: "Plan", movements: [movement])],
                                     workouts: [TrainingWorkout(name: "Press", startedAt: date, endedAt: date,
                                                                movements: [movement])],
                                     active: TrainingWorkout(name: "Next", movements: [movement]), deletedIDs: ["old-set": date])
        doc.training.weightUnit = .kilograms

        var envelope = doc
        envelope.meals = []
        let fields = String(decoding: try LedgerCoding.encoder().encode(envelope), as: UTF8.self)
        XCTAssertEqual(fields.components(separatedBy: #","meals":[]"#).count - 1, 1)
        try await store.commit(doc)
        let cached = await store.cachedMealCount
        XCTAssertEqual(cached, 1, "Only the splice retains a meal cache entry")
        try await assertCanonical(store)
    }

    func testOpenSweepsOnlyLedgerTemporaryFiles() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in [".ledger-old.tmp", "export.tmp", ".ledger-keep.json"] {
            try Data().write(to: directory.appendingPathComponent(name))
        }
        _ = try LedgerStore(directory: directory)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)),
                       ["photos", "export.tmp", ".ledger-keep.json"])
    }

    func testOpenWhileWriterIsCheckingDestinationPreservesLiveTemporaryFile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ledger.json")
        let data = try LedgerCoding.encoder().encode(LedgerDocument.empty)
        _ = try LedgerFileStamp.replace(url, with: data) {
            _ = try LedgerStore(directory: directory)
        }
        XCTAssertEqual(try Data(contentsOf: url), data)
    }

    func testUnreadableReplacementSurvivesSave() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LedgerStore(directory: directory)
        try await store.save(sampleMeal())
        let url = directory.appendingPathComponent("ledger.json")
        for invalid in ["{truncated", "{}"] {
            let bytes = Data(invalid.utf8)
            try bytes.write(to: url, options: .atomic)
            do {
                try await store.save(sampleMeal(id: "later"))
                XCTFail("Overwrote unreadable diary")
            } catch LedgerError.unreadableLedger(let message) {
                if invalid == "{}" { XCTAssertEqual(message, "missing schemaVersion") }
            }
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
    }

    func testStoreEditsDeletesBothImportsRemovalAndSetSaveMatchWholeEncoder() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LedgerStore(directory: directory)
        var meal = sampleMeal()
        meal.name = "Café"
        meal.items[0].confidence = 0.0
        try await store.save(meal)
        try await assertCanonical(store)

        // Swift equality coalesces these spellings and zero signs, but JSON preserves both.
        meal.name = "Cafe\u{301}"
        meal.items[0].confidence = -0.0
        try await store.save(meal)
        try await assertCanonical(store)
        let receipt = try await store.deleteForUndo(id: meal.id, at: meal.updatedAt)
        try await assertCanonical(store)
        _ = try await store.restore(receipt, at: meal.updatedAt)
        try await assertCanonical(store)
        try await store.deleteMeal(id: meal.id)
        try await assertCanonical(store)

        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "food-log", withExtension: "csv", subdirectory: "Fixtures/MacroFactor"))
        let parsed = try MacroFactorFoodLog.parse(Data(contentsOf: fixture))
        let plan = MacroFactorPlan(parsed, document: await store.snapshot(), zone: TimeZone(secondsFromGMT: 0)!)
        let counts = try await store.importMacroFactor(plan)
        XCTAssertGreaterThan(counts.mealsAdded, 0)
        try await assertCanonical(store)

        let source = try LedgerStore(directory: directory.appendingPathComponent("source"))
        var newer = try XCTUnwrap(plan.meals.first)
        newer.updatedAt.addTimeInterval(86400)
        newer.name = "Edited in backup"
        try await source.save(newer)
        try await source.save(sampleMeal(id: "local"))
        let backup = directory.appendingPathComponent("diary.bakerbackup")
        try await source.export(to: backup)
        let restored = try await store.importArchive(at: backup)
        XCTAssertEqual(restored.mealsUpdated, 1)
        XCTAssertEqual(restored.mealsAdded, 1)
        try await assertCanonical(store)
        try await store.removeMacroFactorHistory()
        try await assertCanonical(store)

        let repeated = try await store.importMacroFactor(plan)
        XCTAssertEqual(repeated.mealsAdded, counts.mealsAdded)
        try await assertCanonical(store)

        let press = TrainingExercise(id: "press", name: "Press", category: "Chest", equipment: "Machine", mode: .weighted)
        let movement = TrainingMovement(exercise: press, sets: [TrainingSet(reps: 8, completed: true)])
        try await store.saveTraining(TrainingState(active: TrainingWorkout(name: "Workout", movements: [movement])))
        try await assertCanonical(store)
    }

    func testColdCachePreservesBothSpellingsInOlderDiaryWithRepeatedID() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var first = sampleMeal()
        first.name = "Café"
        var second = first
        second.name = "Cafe\u{301}"
        XCTAssertEqual(first, second)
        let document = LedgerDocument(meals: [first, second])
        let url = directory.appendingPathComponent("ledger.json")
        try LedgerCoding.encoder().encode(document).write(to: url)
        let store = try LedgerStore(directory: directory, scheduleCacheFill: false)
        await store.warmNextMealBatch()
        try await store.setPreference("appearance", to: "dark")
        try await assertCanonical(store)
    }

    func testNewerReplacementAfterCommitSurvivesAndTemporaryFileIsRemoved() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LedgerStore(directory: directory)
        try await store.save(sampleMeal())
        let previous = await store.snapshot()
        let url = directory.appendingPathComponent("ledger.json")
        let newer = Data(#"{"schemaVersion":99}"#.utf8)
        try newer.write(to: url, options: .atomic)
        do {
            try await store.deleteMeal(id: previous.meals[0].id)
            XCTFail("Deleted a meal over a newer schema")
        } catch let error as LedgerError {
            XCTAssertEqual(error, .newerSchema(found: 99, supported: LedgerDocument.currentSchemaVersion))
        }
        let afterFailure = await store.snapshot()
        XCTAssertEqual(afterFailure, previous)
        XCTAssertEqual(try Data(contentsOf: url), newer)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)), ["ledger.json", "photos"])
        try LedgerCoding.encoder().encode(previous).write(to: url, options: .atomic)
        try await store.deleteMeal(id: previous.meals[0].id)
        try await assertCanonical(store)
    }

    func testSaveAfterOneWarmBatchEncodesMissingMealsAndStopsOldFill() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let template = sampleMeal()
        let meals = (0..<65).map { index in
            var meal = template
            meal.id = "meal-\(index)"
            return meal
        }
        let url = directory.appendingPathComponent("ledger.json")
        try LedgerCoding.encoder().encode(LedgerDocument(meals: meals)).write(to: url)
        let store = try LedgerStore(directory: directory, scheduleCacheFill: false)
        let more = await store.warmNextMealBatch()
        XCTAssertTrue(more)
        var edited = meals[0]
        edited.items[0].name = "Edited during fill"
        try await store.save(edited)
        try await assertCanonical(store)
        let stillWarming = await store.warmNextMealBatch()
        XCTAssertFalse(stillWarming)
        try await store.deleteMeal(id: meals[64].id)
        try await assertCanonical(store)
    }
}
