import Foundation
import XCTest
import BakerNutrition
@testable import BakerLedger

final class LedgerRecipeTests: XCTestCase {
    private let start = date("2026-10-01T08:00:00.000Z")

    private func recipe() -> LedgerRecipe {
        LedgerRecipe(name: "Oat pudding", ingredients: [
            LedgerRecipeIngredient(foodId: "custom:oats", name: "Oats", grams: 50, servingLabel: "1 scoop", servingQuantity: 2,
                                   per100g: .init(calories: 400, protein: 20, carbs: 60, fat: 10),
                                   nutrientsPer100g: .init([.sodium: 24, .fiber: 8, .addedSugars: 0])),
            LedgerRecipeIngredient(name: "Milk", grams: 200, per100g: .init(calories: 60, protein: 3, carbs: 5, fat: 3),
                                   nutrientsPer100g: .init([.sodium: 30, .calcium: 125, .addedSugars: 0]))
        ], servings: 2, cookedGrams: 300, createdAt: start, updatedAt: start)
    }

    func testCookedYieldAndServingUseTheIngredientSnapshots() throws {
        let recipe = recipe()
        let food = try recipe.asFood()
        XCTAssertEqual(recipe.id, recipe.id.lowercased())
        XCTAssertTrue(recipe.id.hasPrefix("recipe:"))
        XCTAssertEqual(food.id, recipe.id)
        XCTAssertFalse(food.id.hasPrefix("recipe:recipe:"))
        XCTAssertEqual(food.name, recipe.name)
        XCTAssertEqual(food.portions, [.init(label: "1 serving", grams: 150), .hundredGrams])
        let serving = food.nutrients(for: food.portions[0])
        XCTAssertEqual(serving[.energy], 160)
        XCTAssertEqual(serving[.protein], 8)
        XCTAssertEqual(serving[.carbs], 20)
        XCTAssertEqual(serving[.fat], 5.5)
        XCTAssertEqual(food.per100g.calories, 320.0 / 300 * 100, accuracy: 1e-12)
        XCTAssertEqual(serving[.sodium], 36)
        XCTAssertEqual(serving[.addedSugars], 0)
        XCTAssertNil(serving[.fiber])
        XCTAssertNil(serving[.calcium])
    }

    func testUncookedYieldAndUnspecifiedServings() throws {
        var recipe = recipe()
        recipe.cookedGrams = nil
        var food = try recipe.asFood()
        XCTAssertEqual(food.portions[0].grams, 125)
        XCTAssertEqual(food.nutrients(for: food.portions[0])[.energy], 160)
        recipe.servings = nil
        food = try recipe.asFood()
        XCTAssertEqual(food.portions[0].grams, 250)
        XCTAssertEqual(food.nutrients(for: food.portions[0])[.energy], 320)
        recipe.cookedGrams = 300
        XCTAssertEqual(try recipe.asFood().portions[0].grams, 300)
    }

    func testMissingProfileKeepsOnlyEnergyAndMacros() throws {
        var recipe = recipe()
        recipe.ingredients[1].nutrientsPer100g = nil
        let food = try recipe.asFood()
        XCTAssertEqual(Set(food.nutrients.values.keys), [.energy, .protein, .carbs, .fat])
    }

    func testStoreRejectsInvalidRecipesWithoutChangingItsDiary() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        let original = try await store.upsertRecipe(recipe())
        let mutations: [(inout LedgerRecipe) -> Void] = [
            { $0.id = UUID().uuidString }, { $0.id = "recipe:invalid" }, { $0.name = " \n" }, { $0.ingredients = [] },
            { $0.ingredients[0].name = " \n " },
            { $0.ingredients[1].grams = 0 }, { $0.ingredients[1].grams = -2 }, { $0.ingredients[0].grams = .nan },
            { $0.cookedGrams = 0 }, { $0.cookedGrams = .infinity }, { $0.servings = -1 }, { $0.servings = .nan },
            { $0.ingredients[0].servingQuantity = 0 }, { $0.ingredients[0].servingQuantity = -1 },
            { $0.ingredients[0].servingQuantity = .infinity },
            { $0.ingredients[0].per100g.calories = .nan }, { $0.ingredients[0].per100g.protein = -.infinity },
            { $0.ingredients[0].per100g.carbs = -1 }, { $0.ingredients[0].per100g.fat = -1 },
            { $0.ingredients[0].nutrientsPer100g?[.sodium] = .infinity },
            { $0.ingredients[0].nutrientsPer100g?[.energy] = -1 }
        ]
        for mutate in mutations {
            var invalid = original
            mutate(&invalid)
            do {
                try await store.upsertRecipe(invalid)
                XCTFail("saved invalid recipe")
            } catch LedgerRecipeError.invalidRecipe {}
        }
        let reopened = try LedgerStore(directory: directory)
        let snapshot = await reopened.snapshot()
        XCTAssertEqual(snapshot.recipes, [original])
    }

    func testStoreKeepsCreationAndDeletionTimesAcrossReopenAndRetry() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        var edit = try await store.upsertRecipe(recipe())
        edit.updatedAt = start.addingTimeInterval(10)
        edit.createdAt = edit.updatedAt
        edit.name = "Edited"
        let saved = try await store.upsertRecipe(edit)
        XCTAssertEqual(saved.createdAt, start)
        edit.name = "After clock adjustment"
        edit.updatedAt = start.addingTimeInterval(5)
        let earlier = try await store.upsertRecipe(edit)
        XCTAssertEqual(earlier.createdAt, start)
        XCTAssertEqual(earlier.updatedAt, edit.updatedAt)
        XCTAssertEqual(earlier.name, edit.name)
        let deletedAt = start.addingTimeInterval(20)
        try await store.deleteRecipe(id: edit.id, at: deletedAt)
        try await store.deleteRecipe(id: edit.id, at: start.addingTimeInterval(40))
        let reopened = try LedgerStore(directory: directory)
        let deleted = await reopened.snapshot()
        XCTAssertEqual(deleted.recipes, [])
        XCTAssertEqual(deleted.deletedRecipes, [edit.id: deletedAt])
        edit.updatedAt = deletedAt
        do {
            try await reopened.upsertRecipe(edit)
            XCTFail("resurrected a deletion on a timestamp tie")
        } catch { XCTAssertEqual(error as? LedgerRecipeError, .staleRecipe(edit.id)) }
        edit.updatedAt = deletedAt.addingTimeInterval(1)
        let restored = try await reopened.upsertRecipe(edit)
        let snapshot = await reopened.snapshot()
        XCTAssertEqual(snapshot.recipes, [restored])
        XCTAssertTrue(snapshot.deletedRecipes.isEmpty)
    }

    func testBackupMergeKeepsTheNewestRecipeOrDeletionInEitherDirection() async throws {
        let directory = try temporaryDirectory()
        let source = try LedgerStore(directory: directory)
        let target = try LedgerStore(directory: try temporaryDirectory())
        var item = try await source.upsertRecipe(recipe())
        let old = directory.appendingPathComponent("old.bakerbackup")
        try await source.export(to: old)
        let first = try await target.importArchive(at: old)
        XCTAssertEqual(first.recipesAdded, 1)
        item.name = "Revised"
        item.updatedAt = start.addingTimeInterval(10)
        try await source.upsertRecipe(item)
        let newer = directory.appendingPathComponent("new.bakerbackup")
        try await source.export(to: newer)
        let revised = try await target.importArchive(at: newer)
        XCTAssertEqual(revised.recipesUpdated, 1)
        try await target.importArchive(at: old)
        let updated = await target.snapshot()
        XCTAssertEqual(updated.recipes, [item])

        try await source.deleteRecipe(id: item.id, at: item.updatedAt)
        let deletion = directory.appendingPathComponent("deleted.bakerbackup")
        try await source.export(to: deletion)
        try await target.importArchive(at: deletion)
        try await target.importArchive(at: old)
        try await target.importArchive(at: newer)
        let deleted = await target.snapshot()
        XCTAssertEqual(deleted.recipes, [])
        XCTAssertEqual(deleted.deletedRecipes, [item.id: item.updatedAt])

        item.updatedAt = start.addingTimeInterval(20)
        try await source.upsertRecipe(item)
        let restored = directory.appendingPathComponent("restored.bakerbackup")
        try await source.export(to: restored)
        try await target.importArchive(at: restored)
        try await target.importArchive(at: deletion)
        try await target.importArchive(at: restored)
        let result = await target.snapshot()
        XCTAssertEqual(result.recipes, [item])
        XCTAssertEqual(result.deletedRecipes, [:])
    }

    func testUnrelatedSavePreservesInvalidRecipeOnDisk() async throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent(LedgerStore.documentName)
        var invalid = recipe()
        invalid.ingredients[0].grams = 0
        let document = LedgerDocument(recipes: [invalid])
        let bytes = try LedgerCoding.encoder().encode(document)
        try bytes.write(to: file)
        let store = try LedgerStore(directory: directory)
        let opened = await store.snapshot()
        XCTAssertEqual(opened.recipes, [invalid])
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try await store.setPreference("units", to: "metric")
        var expected = document
        expected.preferences["units"] = "metric"
        XCTAssertEqual(try Data(contentsOf: file), try LedgerCoding.encoder().encode(expected))
    }

    func testIncomingSubmillisecondRecipeLosesTieWithDeletion() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        var item = try await store.upsertRecipe(recipe())
        try await store.deleteRecipe(id: item.id, at: start)
        item.createdAt = start.addingTimeInterval(0.0004)
        item.updatedAt = start.addingTimeInterval(0.0004)
        let incoming = try LedgerRecipe.validatedForImport([item])
        XCTAssertEqual(incoming.first?.createdAt, start)
        XCTAssertEqual(incoming.first?.updatedAt, start)

        let manifest = LedgerArchive.Manifest(format: LedgerArchive.format, formatVersion: 1, exportedAt: start,
                                              document: LedgerDocument(recipes: [item]))
        // The ordinary ledger encoder emits milliseconds. Write the extra digits into the archive itself.
        let json = String(decoding: try LedgerCoding.encoder().encode(manifest), as: UTF8.self)
            .replacingOccurrences(of: ".000Z", with: ".0004Z")
        let url = directory.appendingPathComponent("tie.bakerbackup")
        try StoredZip.write(to: url, entries: [{ .init(name: LedgerArchive.documentEntry, data: Data(json.utf8)) }])
        try await store.importArchive(at: url)
        let snapshot = await store.snapshot()
        XCTAssertTrue(snapshot.recipes.isEmpty)
        XCTAssertEqual(snapshot.deletedRecipes[item.id], start)
    }

    func testDuplicateAndInvalidRecipeBackupsCannotPartiallyImport() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        let good = recipe()
        var bad = recipe()
        bad.cookedGrams = 0
        for recipes in [[good, bad], [good, good]] {
            let document = LedgerDocument(meals: [sampleMeal()], recipes: recipes)
            let manifest = LedgerArchive.Manifest(format: LedgerArchive.format, formatVersion: 1, exportedAt: start, document: document)
            let url = directory.appendingPathComponent("invalid.bakerbackup")
            try StoredZip.write(to: url, entries: [{ .init(name: LedgerArchive.documentEntry, data: try LedgerCoding.encoder().encode(manifest)) }])
            do {
                try await store.importArchive(at: url)
                XCTFail("imported invalid recipes")
            } catch LedgerArchiveError.invalidContent {}
            let after = await store.snapshot()
            XCTAssertEqual(after, .empty)
        }
    }
}
