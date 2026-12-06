import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

@MainActor
final class RecipeLibraryTests: XCTestCase {
    private let day = "2026-10-10"
    private let date = Date(timeIntervalSince1970: 1_791_625_800)

    func testYieldsFromBasketThroughLibraryAndLoggedPortion() async throws {
        let bank = try testFoodBank()
        let rice = try XCTUnwrap(bank.food(id: "fdc:rice"))
        let cases = [("2", "300", 150.0, 130.0), ("2", "", 100, 130), ("", "300", 300, 260), ("", "", 200, 260), ("0.5", "", 400, 520)]
        for (count, cooked, grams, calories) in cases {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let ledger = LocalLedger(directory: directory)
            let service = FoodBankMealService(ledger: ledger, bank: { bank })
            let model = FoodLogModel(service: service, day: day, loggedAt: date)
            await model.load()
            for _ in 0..<2 { model.add(FoodSelection(food: rice, portion: .hundredGrams, quantity: 1)) }
            XCTAssertEqual(model.basket.count, 2)
            var draft = RecipeDraft(basket: model.basket)
            draft.name = "Pilaf"
            draft.servings = count
            draft.cookedGrams = cooked
            try await model.saveRecipe(draft)
            XCTAssertEqual(model.basket.map(\.food.id), [draft.id])
            let portion = try XCTUnwrap(model.basket.first)
            XCTAssertEqual(portion.quantity, 1)
            XCTAssertEqual(portion.portion.label, "1 serving")
            XCTAssertEqual(portion.grams, grams)
            XCTAssertEqual(model.basketTotals.calories, calories)
            let logged = await model.save()
            XCTAssertEqual(logged?.totals.calories, calories)
            let document = try await ledger.open().snapshot()
            XCTAssertEqual(document.meals.first?.items.map(\.foodId), [draft.id])
            XCTAssertEqual(document.recipes.first?.ingredients.count, 2)
            XCTAssertEqual(document.recipes.first?.ingredients.first?.nutrientsPer100g, rice.nutrients)
        }
    }

    func testRecipeKeepsExcludedBasketLinesInOrder() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bank = try testFoodBank()
        let service = FoodBankMealService(ledger: LocalLedger(directory: directory), bank: { bank })
        let model = FoodLogModel(service: service, day: day, loggedAt: date)
        await model.load()
        let rice = try XCTUnwrap(model.topMatch("rice"))
        let banana = try XCTUnwrap(model.topMatch("banana"))
        model.add(rice)
        model.add(banana)
        var draft = RecipeDraft(basket: model.basket)
        draft.name = "Rice"
        draft.ingredients.removeLast()
        try await model.saveRecipe(draft)
        XCTAssertEqual(model.basket.map(\.food.id), [draft.id, banana.food.id])
        XCTAssertEqual(model.basket.last, banana)
        XCTAssertEqual(model.basket.first?.quantity, 1)

        let originalServing = try XCTUnwrap(model.basket.first)
        var second = RecipeDraft(basket: model.basket)
        second.name = "Banana"
        second.ingredients.removeFirst()
        try await model.saveRecipe(second)
        XCTAssertEqual(model.basket.first, originalServing)
        XCTAssertEqual(model.basket.last?.food.id, second.id)
    }

    func testRecipeFromNonAdjacentLinesKeepsTheReviewedMiddleLine() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bank = try FoodBank.loadBundled()
        let ledger = LocalLedger(directory: directory)
        let model = FoodLogModel(service: FoodBankMealService(ledger: ledger, bank: { bank }), day: day, loggedAt: date)
        await model.load()
        model.readDescription("banana, some rice, honey")
        let gap = try XCTUnwrap(model.localDraft?.gap)
        XCTAssertTrue(model.beginEstimate(gap))
        var analysis = ScanDevFixtures.describeAnalysis()
        analysis.text = gap.text
        let perceived = PerceivedItem(description: "rice", grams: 180, confidence: 0.8)
        analysis.items = [perceived]
        model.acceptEstimate(ScanReviewMatcher.items(for: [perceived], library: FoodLibrary(bank: bank)),
                             analysis: analysis, replacing: gap.id)
        XCTAssertTrue(model.addDraft())
        XCTAssertEqual(model.basket.count, 3)
        let rice = try XCTUnwrap(model.basket.dropFirst().first)
        var draft = RecipeDraft(basket: model.basket)
        draft.name = "Banana and honey"
        draft.ingredients.remove(at: 1)
        try await model.saveRecipe(draft)
        XCTAssertEqual(model.basket.map(\.food.id), [draft.id, rice.food.id])
        XCTAssertEqual(model.basket.last, rice)
        _ = await model.save()
        let document = try await ledger.open().snapshot()
        let meal = try XCTUnwrap(document.meals.first)
        XCTAssertEqual(meal.items.map(\.foodId), [draft.id, rice.food.id])
        XCTAssertEqual(meal.items.map(\.perceived), [nil, perceived])
        XCTAssertEqual(meal.items.last?.grams, rice.grams)
        XCTAssertEqual(meal.provenance.perceptionModel, analysis.perceptionModel)
    }

    func testIngredientGramsRoundForDisplayAndKeepExactSnapshotUntilEdited() throws {
        let bank = try testFoodBank()
        let rice = try XCTUnwrap(bank.food(id: "fdc:rice"))
        var draft = RecipeDraft(basket: [.defaultSelection(of: rice)])
        draft.name = "Rice"
        var recipe = try XCTUnwrap(draft.definition(at: date))
        recipe.ingredients[0].grams = 3 * 28.35
        var edit = RecipeDraft(recipe: recipe)
        XCTAssertEqual(edit.ingredients[0].grams, "85.05")
        XCTAssertEqual(edit.definition(at: date)?.ingredients, recipe.ingredients)
        edit.ingredients[0].grams = "85.06"
        XCTAssertEqual(edit.definition(at: date)?.ingredients.first?.grams, 85.06)
    }

    func testSearchOftenLastUseAndTwoLoggedServingsSurviveEditAndDelete() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bank = try testFoodBank()
        let ledger = LocalLedger(directory: directory)
        let date = self.date
        let service = FoodBankMealService(ledger: ledger, bank: { bank }, now: { date })
        let model = FoodLogModel(service: service, day: day, loggedAt: date)
        await model.load()
        let rice = try XCTUnwrap(model.topMatch("rice"))
        let banana = try XCTUnwrap(model.topMatch("banana"))
        var unused = RecipeDraft(basket: [rice])
        unused.name = "Apple pilaf"
        try await model.saveRecipe(unused)
        var draft = RecipeDraft(basket: [rice, banana])
        draft.name = "Zesty pilaf"
        draft.servings = "2"
        draft.cookedGrams = "300"
        try await model.saveRecipe(draft)
        model.query = "Zesty pilaf"
        XCTAssertEqual(model.ownResults.map(\.food.id), [draft.id])
        XCTAssertTrue(model.customFoods.isEmpty)
        XCTAssertFalse(model.bankResults.contains { $0.food.id == draft.id })
        let library = try await service.library()
        XCTAssertEqual(library.matches(for: draft.name).first?.food.id, draft.id)
        let selection = FoodSelection.defaultSelection(of: try XCTUnwrap(model.food(id: draft.id)))
        XCTAssertEqual(selection.grams, 150)
        for id in ["first", "second"] {
            _ = try await service.save([selection], id: id, day: day, loggedAt: date.addingTimeInterval(1))
        }
        let store = try await ledger.open()
        let before = await store.snapshot().meals
        await model.reload()
        XCTAssertEqual(model.recipeShelf.map(\.food.id), [draft.id, unused.id])
        XCTAssertEqual(model.recents.first?.food.id, draft.id)
        XCTAssertEqual(model.recipeShelf.first?.lastServing?.grams, 150)
        var edit = RecipeDraft(recipe: try XCTUnwrap(model.recipe(id: draft.id)))
        edit.ingredients.removeLast()
        edit.ingredients[0].grams = "300"
        try await model.saveRecipe(edit)
        let changed = try XCTUnwrap(model.food(id: draft.id))
        XCTAssertNotEqual(FoodSelection.defaultSelection(of: changed).totals, selection.totals)
        XCTAssertNil(model.recipe(id: draft.id)?.ingredients.first?.servingLabel)
        try await model.deleteRecipe(id: draft.id)
        XCTAssertNil(model.food(id: draft.id))
        let after = await store.snapshot()
        XCTAssertEqual(after.meals, before)
        XCTAssertEqual(after.deletedRecipes[draft.id], date)
        do {
            try await model.saveRecipe(edit)
            XCTFail("An edit at the deletion timestamp must fail")
        } catch LedgerRecipeError.staleRecipe(let id) { XCTAssertEqual(id, draft.id) }
    }

    func testShelfUsesLatestOfSaveAndUseAndSearchFindsOlderRecipes() async throws {
        let bank = try testFoodBank()
        let rice = try XCTUnwrap(bank.food(id: "fdc:rice"))
        let recipes = try (0..<10).map { index in
            var draft = RecipeDraft(basket: [.defaultSelection(of: rice)])
            draft.name = "Pilaf \(index)"
            return try XCTUnwrap(draft.definition(at: date.addingTimeInterval(Double(index))))
        }
        var used = LedgerMeal.fixture(items: [.fixture(name: "Pilaf 0", foodId: recipes[0].id)])
        used.createdAt = date.addingTimeInterval(8.5)
        used.updatedAt = used.createdAt
        let library = FoodLibrary(bank: bank, recipes: recipes, meals: [used], now: date.addingTimeInterval(20))
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, _ in throw FoodBankMealError.invalidSelection })
        await model.load()
        XCTAssertEqual(model.recipeShelf.map(\.food.id), [9, 0, 8, 7, 6, 5, 4, 3].map { recipes[$0].id })
        model.query = "Pilaf 2"
        XCTAssertTrue(model.ownResults.contains { $0.food.id == recipes[2].id })
    }

    func testInvalidRecipeIsSkippedAndOtherFoodsRemainSearchable() throws {
        let bank = try testFoodBank()
        let rice = try XCTUnwrap(bank.food(id: "fdc:rice"))
        var draft = RecipeDraft(basket: [.defaultSelection(of: rice)])
        draft.name = "Pilaf"
        for invalid in ["0", "-3", "nan", "1.3.2"] {
            draft.servings = invalid
            XCTAssertNil(draft.definition(at: date))
        }
        draft.servings = ""
        for invalid in ["0", "-3", "1e-308"] {
            draft.cookedGrams = invalid
            XCTAssertNil(draft.definition(at: date))
        }
        draft.cookedGrams = ""
        let valid = try XCTUnwrap(draft.definition(at: date))
        var bad = valid
        bad.id = "recipe:\(UUID().uuidString)"
        bad.ingredients[0].grams = 0
        let library = FoodLibrary(bank: bank, recipes: [bad, valid])
        XCTAssertEqual(library.recipes.map(\.id), [valid.id])
        XCTAssertNil(library.food(id: bad.id))
        XCTAssertEqual(library.search("Pilaf").map(\.food.id), [valid.id])
        XCTAssertNotNil(library.food(id: rice.id))
    }

    func testCustomFoodEditPreservesIdentityMetadataAndLoggedMeal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bank = try testFoodBank()
        let ledger = LocalLedger(directory: directory)
        let service = FoodBankMealService(ledger: ledger, bank: { bank })
        let barcode = BarcodeLookupService(foods: service, remote: { _ in .notFound })
        let food = LedgerFood(id: "off:4006381333931", name: "Crackers", brand: "Acme", barcode: "4006381333931",
            source: .openFoodFacts, nutrients: NutrientProfile([.energy: 301.2345, .protein: 3.4567, .fat: 4, .carbs: 45, .magnesium: 7]),
            portions: [.init(label: "packet", grams: 32.12345), .init(label: "2 packets", grams: 64.2469)],
            createdAt: date, updatedAt: date)
        _ = try await service.saveCustomFood(food)
        let model = FoodLogModel(service: service, day: day, loggedAt: date)
        await model.load()
        let original = try XCTUnwrap(model.customDefinition(id: food.id))
        var edit = CustomFoodDraft(editing: original)
        XCTAssertEqual(edit.basis, .perServing)
        XCTAssertEqual(edit.values[.energy], "96.77")
        XCTAssertEqual(edit.servingGrams, "32.12")
        XCTAssertEqual(edit.ledgerFood(now: date), original)
        var withoutPortion = food
        withoutPortion.portions = [.hundredGrams]
        let per100 = CustomFoodDraft(editing: withoutPortion)
        XCTAssertEqual(per100.basis, .per100)
        XCTAssertEqual(per100.values[.energy], "301.23")
        XCTAssertEqual(per100.ledgerFood(now: date), withoutPortion)
        let serving = FoodSelection.defaultSelection(of: try XCTUnwrap(model.customFoods.first))
        _ = try await service.save([serving], id: "first", day: day, loggedAt: date)
        let store = try await ledger.open()
        let meals = await store.snapshot().meals
        edit.name = "Wholegrain crackers"
        edit.values[.energy] = "100"
        _ = try await barcode.save(edit)
        let document = await store.snapshot()
        var expected = original
        expected.name = edit.name
        expected.nutrients[.energy] = 100 * (100 / 32.12345)
        expected.updatedAt = try XCTUnwrap(document.customFoods.first?.updatedAt)
        XCTAssertEqual(document.customFoods, [expected])
        XCTAssertEqual(document.meals, meals)
    }
}
