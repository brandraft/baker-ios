import Foundation
import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

@MainActor
final class FoodLogModelTests: XCTestCase {
    private struct Failure: Error {}

    private func meal(_ id: String) -> Meal {
        Meal(id: id, userId: "local", dailyLogId: "2026-10-10", mealType: .snack, name: "x",
             totals: NutritionTotals(calories: 0, protein: 0, carbs: 0, fat: 0), portionDescription: "", source: .manual,
             createdAt: "2026-10-10T08:00:00Z")
    }

    private func library() throws -> FoodLibrary {
        let bank = try testFoodBank()
        let banana = try XCTUnwrap(bank.food(id: "fdc:banana"))
        var serving = FoodSelection.defaultSelection(of: banana)
        serving.quantity = 2
        let meal = LedgerMeal.fixture(items: [
            serving.ledgerItem(id: "banana"), .fixture(name: "Retired", foodId: "seed:old"),
        ])
        return FoodLibrary(bank: bank, meals: [meal], now: meal.createdAt, timeZone: TimeZone(secondsFromGMT: 0)!)
    }

    func testRecipeTotalsSumTheIngredientsAndWaitForValidValues() throws {
        let rice = LedgerRecipeIngredient(name: "Rice", grams: 200, per100g: NutritionValues(calories: 130, protein: 2.7, carbs: 28, fat: 0.3))
        let oil = LedgerRecipeIngredient(name: "Oil", grams: 10, per100g: NutritionValues(calories: 884, protein: 0, carbs: 0, fat: 100))
        let recipe = LedgerRecipe(id: "recipe:" + UUID().uuidString, name: "Rice bowl", ingredients: [rice, oil], servings: nil, cookedGrams: nil,
                                  createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0))
        var draft = RecipeDraft(recipe: recipe)
        let totals = try XCTUnwrap(FoodLogModel.recipeTotals(draft))
        XCTAssertEqual(totals.calories, 260 + 88.4, accuracy: 0.001)
        XCTAssertEqual(totals.protein, 5.4, accuracy: 0.001)
        XCTAssertEqual(totals.carbs, 56, accuracy: 0.001)
        XCTAssertEqual(totals.fat, 0.6 + 10, accuracy: 0.001)
        draft.ingredients[0].grams = "100"
        XCTAssertEqual(try XCTUnwrap(FoodLogModel.recipeTotals(draft)).calories, 130 + 88.4, accuracy: 0.001, "edited grams count")
        draft.name = " "
        XCTAssertNil(FoodLogModel.recipeTotals(draft), "no total while the recipe can't be saved")
    }

    func testPerHundredGramHeaderRequiresEveryLoggedPortionToWeighOneHundredGrams() throws {
        let banana = try XCTUnwrap(testFoodBank().food(id: "fdc:banana"))
        let household = FoodSearchResult(food: banana, score: 1)
        let grams = FoodSearchResult(food: banana, score: 1, lastServing: .init(label: "100 g", quantity: 1, grams: 100))
        XCTAssertFalse(FoodLogModel.hasHundredGramBasis([]))
        XCTAssertFalse(FoodLogModel.hasHundredGramBasis([grams, household]))
        XCTAssertTrue(FoodLogModel.hasHundredGramBasis([grams]))
    }

    func testLoadsRecentsAndSearchesAsTheQueryChanges() async throws {
        let library = try library()
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, id in self.meal(id) })
        XCTAssertEqual(model.loadState, .loading)
        await model.load()
        XCTAssertEqual(model.loadState, .ready)
        XCTAssertEqual(model.recents.map(\.food.id), ["fdc:banana"])
        XCTAssertEqual(model.recents.first?.lastServing?.quantity, 2)
        XCTAssertFalse(model.isSearching)
        model.query = "olive"
        XCTAssertEqual(model.results.first?.food.id, "fdc:oil")
        model.query = "  "
        XCTAssertEqual(model.results, [])
    }

    func testRiceSearchCountsEveryBankMatchAndSeparatesSavedFoods() async throws {
        let bank = try await FoodBank.shared()
        let saved = LedgerFood(id: "custom:rice", name: "Rice", source: .user,
            nutrients: NutrientProfile([.energy: 100]), createdAt: Date(), updatedAt: Date())
        let library = FoodLibrary(bank: bank, customFoods: [saved])
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, id in self.meal(id) })
        await model.load()
        model.query = "rice"
        XCTAssertEqual(model.results.count, 30)
        XCTAssertEqual(model.ownResults.map(\.food.id), [saved.id])
        XCTAssertEqual(model.bankResults.count, 29)
        XCTAssertEqual(model.bankMatchCount, 403)
        XCTAssertEqual(model.bankMatchCount, bank.search("rice", limit: bank.foods.count).count)
        model.query = "r"
        let all = bank.search("r", limit: bank.foods.count)
        XCTAssertGreaterThan(all.count, 30)
        XCTAssertEqual(model.bankMatchCount, all.count)
        XCTAssertEqual(model.bankResults.map(\.food.id), Array(all.prefix(model.bankResults.count)).map(\.food.id))
    }

    func testYoursCapsThreeHundredFoodsAfterOftenAndKeepsPortionsAndSearch() async throws {
        let now = Date(timeIntervalSince1970: 1_791_625_800)
        let utc = TimeZone(secondsFromGMT: 0)!
        let foods = (0..<300).map { n in
            LedgerFood(id: "custom:food-\(n)", name: "Loaf \(n)", source: .user,
                       nutrients: NutrientProfile([.energy: 220]), createdAt: now, updatedAt: now)
        }
        // The first 25 foods were each logged once at 70 g, a minute apart, newest first; Often takes 12 of them.
        let meals = foods.prefix(25).enumerated().map { index, food in
            var meal = LedgerMeal.fixture(items: [.fixture(name: food.name, foodId: food.id, id: "item-\(index)", grams: 70)])
            meal.id = "meal-\(index)"
            meal.createdAt = now.addingTimeInterval(-60 * Double(index + 1))
            meal.updatedAt = meal.createdAt
            meal.day = LedgerDay.string(for: meal.createdAt, timeZone: utc)
            return meal
        }
        let library = FoodLibrary(bank: try testFoodBank(), customFoods: foods, meals: meals, now: now, timeZone: utc)
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, id in self.meal(id) })
        await model.load()
        XCTAssertEqual(model.yours.map(\.food.id), Array(foods[12..<20]).map(\.id))
        let row = try XCTUnwrap(model.yours.first)
        XCTAssertEqual(FoodSelection.remembered(row.lastServing, of: row.food).grams, 70)
        model.query = "Loaf 299"
        XCTAssertTrue(model.ownResults.contains { $0.food.id == foods[299].id })
        model.query = "  Mystery Pudding  "
        XCTAssertEqual(model.newFoodName, "Mystery Pudding")
    }

    func testBasketPortionEditKeepsLineAndRecomputesTotals() async throws {
        let library = try library()
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, id in self.meal(id) })
        await model.load()
        var line = FoodSelection.defaultSelection(of: try XCTUnwrap(model.food(id: "fdc:banana")))
        model.add(line)
        line.quantity = 2.5
        model.updateBasketLine(line)
        XCTAssertEqual(model.basket, [line])
        XCTAssertEqual(model.basketTotals.calories, line.totals.calories)
        line.quantity = 0
        model.updateBasketLine(line)
        XCTAssertEqual(model.basket.first?.quantity, 2.5)
        model.remove(id: line.id)
        XCTAssertEqual(model.removedName, line.food.name)
        XCTAssertTrue(model.basket.isEmpty)
        model.undoRemoval()
        XCTAssertEqual(model.basket.first?.quantity, 2.5)
        XCTAssertNil(model.removedName)
    }

    func testDeletionRemovesLibraryRowsAndKeepsBasket() async throws {
        let bank = try testFoodBank()
        let saved = LedgerFood(id: "custom:bar", name: "My bar", source: .user,
            nutrients: NutrientProfile([.energy: 400, .protein: 10, .carbs: 50, .fat: 18]),
            createdAt: Date(), updatedAt: Date())
        var deleted: [String] = []
        let meal = LedgerMeal.fixture(items: [.fixture(name: saved.name, foodId: saved.id)])
        let library = FoodLibrary(bank: bank, customFoods: [saved], meals: [meal], now: meal.createdAt, timeZone: TimeZone(secondsFromGMT: 0)!)
        let model = FoodLogModel(loadLibrary: { library }, deleteFood: { deleted.append($0) }, saveMeal: { _, id in self.meal(id) })
        await model.load()
        let food = try XCTUnwrap(model.food(id: saved.id))
        model.query = "My bar"
        model.add(.defaultSelection(of: food))
        let basket = model.basket
        await model.delete(food)
        XCTAssertEqual(deleted, [saved.id])
        XCTAssertTrue(model.customFoods.isEmpty)
        XCTAssertTrue(model.recents.isEmpty)
        XCTAssertTrue(model.results.isEmpty)
        model.query = "bar"
        XCTAssertFalse(model.results.contains { $0.food.id == saved.id })
        XCTAssertEqual(model.basket, basket)
        XCTAssertFalse(model.canDelete(food))
        XCTAssertFalse(model.canDelete(try XCTUnwrap(bank.food(id: "fdc:rice"))))
    }

    func testFailedDeletionKeepsTheFoodAndCanRetry() async throws {
        let saved = LedgerFood(id: "custom:bar", name: "My bar", source: .user,
            nutrients: NutrientProfile([.energy: 400]), createdAt: Date(), updatedAt: Date())
        let library = FoodLibrary(bank: try testFoodBank(), customFoods: [saved])
        var fails = true
        let model = FoodLogModel(loadLibrary: { library }, deleteFood: { _ in if fails { throw Failure() } }, saveMeal: { _, id in self.meal(id) })
        await model.load()
        let food = try XCTUnwrap(model.food(id: saved.id))
        await model.delete(food)
        XCTAssertTrue(model.deletionFailed)
        XCTAssertEqual(model.customFoods, [food])
        XCTAssertTrue(model.canDelete(food))
        fails = false
        await model.delete(food)
        XCTAssertFalse(model.deletionFailed)
        XCTAssertTrue(model.customFoods.isEmpty)
    }

    func testLoadFailureIsReported() async {
        let model = FoodLogModel(loadLibrary: { throw Failure() }, saveMeal: { _, id in self.meal(id) })
        await model.load()
        XCTAssertEqual(model.loadState, .failed)
    }

    func testBasketTotalsAddAndRemove() async throws {
        let bank = try testFoodBank()
        let model = FoodLogModel(loadLibrary: { FoodLibrary(bank: bank) }, saveMeal: { _, id in self.meal(id) })
        let rice = FoodSelection(id: "r", food: try XCTUnwrap(bank.food(id: "fdc:rice")), portion: FoodPortion(label: "1 cup", grams: 158), quantity: 1)
        let oil = FoodSelection(id: "o", food: try XCTUnwrap(bank.food(id: "fdc:oil")), portion: FoodPortion(label: "1 tbsp", grams: 13.5), quantity: 1)
        model.add(rice)
        model.add(oil)
        model.add(FoodSelection(food: rice.food, portion: rice.portion, quantity: 0))
        XCTAssertEqual(model.basket.map(\.id), ["r", "o"])
        XCTAssertEqual(model.basketTotals.calories, 205 + 119)
        XCTAssertEqual(model.basketGrams, 171.5)
        model.remove(id: "r")
        XCTAssertEqual(model.basket.map(\.id), ["o"])
    }

    func testConfirmedProductStagesTheGramsChosenOnItsCard() async throws {
        let library = try library()
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, id in self.meal(id) })
        await model.load()
        let food = try XCTUnwrap(model.food(id: "fdc:banana"))
        model.stageConfirmedProduct(food, grams: 0)
        model.stageConfirmedProduct(food, grams: FoodSelection.maximumGrams + 1)
        XCTAssertTrue(model.basket.isEmpty)
        model.stageConfirmedProduct(food, grams: 64)
        XCTAssertEqual(model.basket.map(\.grams), [64])
        XCTAssertEqual(model.basket.first?.food.id, food.id)
    }

    func testSearchQueryDoesNotCreateHiddenLocalDraft() async throws {
        let library = try library()
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, id in self.meal(id) })
        await model.load()
        model.query = "2 eggs and toast"
        XCTAssertNil(model.localDraft)
        XCTAssertFalse(model.hasDraft)
        model.query = "xyzq"
        XCTAssertNil(model.localDraft)
        XCTAssertFalse(model.hasDraft)
        model.readDescription("2 eggs and toast")
        XCTAssertNotNil(model.localDraft)
    }

    func testSingleFoodSaveRequiresEmptyBasketAndNoTypedDraft() async throws {
        let library = try library()
        var writes = 0
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, id in
            writes += 1
            return self.meal(id)
        })
        await model.load()
        let selection = try XCTUnwrap(model.topMatch("banana"))
        model.readDescription("banana")
        XCTAssertNotNil(model.localDraft)
        let withDraft = await model.saveSingleFood(selection)
        XCTAssertNil(withDraft)
        model.query = ""
        model.add(selection)
        let withBasket = await model.saveSingleFood(selection)
        XCTAssertNil(withBasket)
        XCTAssertEqual(writes, 0)
        model.remove(id: selection.id)
        let saved = await model.saveSingleFood(selection)
        XCTAssertEqual(saved?.id, model.requestID)
        XCTAssertEqual(writes, 1)
    }

    func testConfirmedProductReplacesOnlyTheUnmatchedDraftLine() async throws {
        let bank = try testFoodBank()
        var library = FoodLibrary(bank: bank)
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, id in self.meal(id) })
        await model.load()
        model.readDescription("banana, xyzzy")
        let before = try XCTUnwrap(model.localDraft)
        let gap = try XCTUnwrap(before.lines.first { $0.selection == nil })
        let product = LedgerFood(id: "off:123", name: "Xyzzy", source: .user,
                                 nutrients: NutrientProfile([.energy: 60]), createdAt: Date(), updatedAt: Date())
        library = FoodLibrary(bank: bank, customFoods: [product])
        await model.reload()
        model.stageConfirmedProduct(try XCTUnwrap(model.food(id: product.id)), grams: 64)
        let after = try XCTUnwrap(model.localDraft)
        XCTAssertEqual(after.lines.map(\.id), before.lines.map(\.id))
        XCTAssertEqual(after.lines.filter { $0.id != gap.id }, before.lines.filter { $0.id != gap.id })
        let replacement = try XCTUnwrap(after.lines.first { $0.id == gap.id }?.selection)
        XCTAssertEqual(replacement.food.id, product.id)
        XCTAssertEqual(replacement.grams, 64)
        XCTAssertTrue(model.basket.isEmpty)
    }

    func testDirectAndBasketSaveSubmitSamePastMomentAndRequestID() async throws {
        let library = try library()
        let moment = FoodLogMoment(day: "2026-10-10", time: Date(timeIntervalSince1970: 1_791_625_800))
        let selection = try XCTUnwrap(library.search("banana").first).food
        let line = FoodSelection.defaultSelection(of: selection)
        var moments: [FoodLogMoment] = []
        var ids: [String] = []
        for direct in [true, false] {
            let model = FoodLogModel(requestID: "fixed", moment: moment, today: "2026-10-12",
                                     loadLibrary: { library }, saveMeal: { _, id, submitted in
                ids.append(id)
                moments.append(submitted)
                return self.meal(id)
            })
            if direct { _ = await model.saveSingleFood(line) }
            else { model.add(line); _ = await model.save() }
        }
        XCTAssertEqual(moments, [moment, moment])
        XCTAssertEqual(ids, ["fixed", "fixed"])
    }

    func testFailedSingleFoodSaveKeepsExactSelectionForRetry() async throws {
        let library = try library()
        var attempts: [[FoodSelection]] = []
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { selections, id in
            attempts.append(selections)
            if attempts.count == 1 { throw Failure() }
            return self.meal(id)
        })
        await model.load()
        let selection = try XCTUnwrap(model.topMatch("banana")).weighing(145)
        let failed = await model.saveSingleFood(selection)
        XCTAssertNil(failed)
        XCTAssertEqual(model.basket, [selection])
        let saved = await model.save()
        XCTAssertEqual(saved?.id, model.requestID)
        XCTAssertEqual(attempts, [[selection], [selection]])
    }

    func testFailedSaveLocksTheBasketAndRetriesTheSamePayloadAndID() async throws {
        let bank = try testFoodBank()
        var attempts: [(Int, String)] = []
        var fail = true
        let model = FoodLogModel(loadLibrary: { FoodLibrary(bank: bank) }, saveMeal: { selections, id in
            attempts.append((selections.count, id))
            if fail { throw Failure() }
            return self.meal(id)
        })
        let rice = FoodSelection(id: "r", food: try XCTUnwrap(bank.food(id: "fdc:rice")), portion: .hundredGrams, quantity: 1)
        let emptySave = await model.save()
        XCTAssertNil(emptySave)
        XCTAssertTrue(attempts.isEmpty, "an empty basket never saves")
        model.add(rice)
        let failed = await model.save()
        XCTAssertNil(failed)
        XCTAssertEqual(model.saveState.errorKey, "meals.saveFailed")
        model.remove(id: "r")
        model.add(rice)
        XCTAssertEqual(model.basket.count, 1, "the submitted basket is read-only")
        fail = false
        let saved = await model.save()
        XCTAssertEqual(saved?.id, model.requestID)
        XCTAssertEqual(attempts.map(\.1), [model.requestID, model.requestID])
        XCTAssertFalse(model.canSave)
    }

    func testGramFieldRestoresEmptyFocusAndRetainsTypedAmountOnRefocus() {
        var field = GramFieldInput("128.4")
        field.edit("128.4") // Becoming first responder can write the same value back.
        field.focus()
        XCTAssertEqual(field.text, "")
        XCTAssertEqual(field.prompt, "128.4")
        XCTAssertEqual(field.amount, "128.4")
        field.end()
        XCTAssertEqual(field.text, "128.4")
        field.focus()
        field.edit("075.0")
        field.end(formatted: "75")
        field.focus()
        XCTAssertEqual(field.text, "75")
        field.edit("")
        field.end()
        XCTAssertEqual(field.text, "")
        XCTAssertNil(field.grams)
    }

    func testServingText() {
        XCTAssertEqual(FoodServingText.serving(label: "1 cup", quantity: 1), "1 cup")
        XCTAssertEqual(FoodServingText.serving(label: "1 cup", quantity: 1.5), "1.5 × 1 cup")
        XCTAssertEqual(FoodServingText.serving(label: "100 g", quantity: 1.5), "150 g")
        XCTAssertEqual(FoodServingText.detail(label: "1 cup", quantity: 1.5, grams: 237), "1.5 × 1 cup · 237 g")
        XCTAssertEqual(FoodServingText.detail(label: "100 g", quantity: 2.5, grams: 250), "250 g")
        XCTAssertEqual(FoodServingText.detail(label: nil, quantity: nil, grams: 220), "220 g")
        XCTAssertEqual(FoodServingText.stepped(1, by: 1), 1.5)
        XCTAssertEqual(FoodServingText.stepped(1.3, by: 1), 1.5)
        XCTAssertEqual(FoodServingText.stepped(1.3, by: -1), 1)
        XCTAssertEqual(FoodServingText.stepped(0.5, by: -1), 0.25)
        XCTAssertEqual(FoodServingText.stepped(0.25, by: 1), 0.5)
    }
    // MARK: Log screens (S4)

    private func food(_ id: String) throws -> Food { try XCTUnwrap(try testFoodBank().food(id: id)) }

    func testPortionScaleWeighsAndKeepsHouseholdPortions() throws {
        let banana = try food("fdc:banana")
        var scale = PortionScale(selection: .defaultSelection(of: banana), startInGrams: true)
        XCTAssertEqual(scale.unit, .grams)
        XCTAssertEqual(scale.grams, 118)
        XCTAssertEqual(scale.ruler, PortionScale.Ruler(range: 0...400, step: 5, major: 10), "three usual portions, rounded up to 100 g")
        XCTAssertEqual(scale.chips.map(\.portion.label), ["1 medium", "1 cup, sliced", "100 g"])
        XCTAssertEqual(scale.household?.portion.label, "1 medium", "118 g reads as 1 medium")
        let usual = scale.selection(id: "a")
        XCTAssertEqual(usual.portion.label, "1 medium")
        XCTAssertEqual(usual.quantity, 1)
        XCTAssertEqual(usual.totals, FoodSelection(id: "a", food: banana, portion: banana.portions[1], quantity: 1).totals)

        scale.set(120)
        XCTAssertNil(scale.household)
        let weighed = scale.selection(id: "b")
        XCTAssertEqual(weighed.portion, .hundredGrams)
        XCTAssertEqual(weighed.grams, 120)
        XCTAssertEqual(weighed.totals, banana.per100g.scaledForTest(1.2), "calories and macros come from per-100 g × grams")

        scale.choose(scale.chips[1])
        XCTAssertEqual(scale.unit, .grams, "150 g sits on a 5 g step, so the scale keeps weighing")
        XCTAssertEqual(scale.grams, 150)
        XCTAssertTrue(scale.isOn(scale.chips[1]))

        scale.choose(scale.chips[0])
        XCTAssertEqual(scale.unit, .portion(FoodPortion(label: "1 medium", grams: 118)), "118 g is off the gram steps: count bananas")
        XCTAssertEqual(scale.ruler.step, 0.25)
        scale.set(1.5)
        XCTAssertEqual(scale.grams, 177)
        XCTAssertEqual(scale.selection(id: "c").quantity, 1.5)

        scale.setGrams(250)
        XCTAssertEqual(scale.unit, .grams)
        XCTAssertEqual(scale.selection(id: "d").portion, .hundredGrams)
        scale.set(-4)
        XCTAssertFalse(scale.selection(id: "e").isValid, "nothing weighed cannot be added")
        scale.setGrams(9_000)
        XCTAssertEqual(scale.grams, FoodSelection.maximumGrams)
    }

    func testPortionScaleKeepsALineInItsPortionAndPicksRulers() throws {
        let oil = try food("fdc:oil")
        let tbsp = try XCTUnwrap(oil.portions.first { $0.label == "1 tbsp" })
        let scale = PortionScale(selection: FoodSelection(food: oil, portion: tbsp, quantity: 2), startInGrams: false)
        XCTAssertEqual(scale.unit, .portion(tbsp))
        XCTAssertEqual(scale.value, 2)
        XCTAssertEqual(scale.ruler, PortionScale.Ruler(range: 0...16, step: 0.5, major: 4))
        let rice = try food("fdc:rice")
        XCTAssertEqual(PortionScale.ruler(for: .portion(rice.portions[0]), usualGrams: 158, value: 1).step, 0.125)
        XCTAssertEqual(PortionScale.ruler(for: .grams, usualGrams: 300, value: 100), PortionScale.Ruler(range: 0...900, step: 10, major: 10))
        XCTAssertEqual(PortionScale.ruler(for: .portion(FoodPortion(label: "1 large egg", grams: 50)), usualGrams: 50, value: 1).step, 0.5)
        XCTAssertEqual(PortionScale(selection: .defaultSelection(of: rice), startInGrams: true).chips.map(\.portion.label), ["1 cup", "100 g"])
    }

    func testSearchHighlightsWordStartsAndNamesTheCorrection() {
        let name = "Yogurt, Greek, plain, lowfat"
        let ranges = LogSearchText.highlights(in: name, tokens: ["greek", "yog"])
        XCTAssertEqual(ranges.map { String(name[$0]) }, ["Yog", "Greek"])
        XCTAssertEqual(LogSearchText.highlights(in: "Rice, white", tokens: ["ice"]), [], "only word starts")
        XCTAssertEqual(LogSearchText.correction(query: "ryce", topName: "Rice, white, cooked"), "rice")
        XCTAssertNil(LogSearchText.correction(query: "greek yog", topName: name))
        XCTAssertNil(LogSearchText.correction(query: "bananas", topName: "Banana, raw"), "a plural is not a correction")
        XCTAssertNil(LogSearchText.correction(query: "ryce", topName: nil))
    }

    func testQuickAddKeypadAndCaloriesFromMacros() {
        var entry = QuickAddEntry()
        XCTAssertFalse(entry.canSave)
        XCTAssertFalse(entry.press("."), "calories are whole numbers")
        for key in ["4", "5", "0"] { entry.press(key) }
        XCTAssertEqual(entry.total, 450)
        XCTAssertFalse(entry.isFromMacros)
        entry.press("⌫")
        XCTAssertEqual(entry.calories, "45")

        entry = QuickAddEntry()
        entry.active = .protein
        for key in ["3", "2"] { entry.press(key) }
        entry.active = .fat
        for key in [".", "5"] { entry.press(key) }
        XCTAssertEqual(entry.fat, "0.5")
        XCTAssertFalse(entry.press("1"), "one decimal")
        XCTAssertEqual(entry.total, 133, "4 × 32 + 9 × 0.5 = 132.5, rounded")
        XCTAssertTrue(entry.isFromMacros)
        XCTAssertTrue(entry.canSave)
        XCTAssertEqual(QuickAddEntry(calories: 540, protein: 32).protein, "32")
    }
}

private extension NutritionValues {
    func scaledForTest(_ factor: Double) -> NutritionValues {
        func r(_ v: Double) -> Double { (v * factor * 10).rounded() / 10 }
        return NutritionValues(calories: (calories * factor).rounded(), protein: r(protein), carbs: r(carbs), fat: r(fat))
    }
}
