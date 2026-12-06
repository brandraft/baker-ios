import Foundation
import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

/// A saved meal's items edit through the review's sheets: amounts, food changes and removals
/// write through the diary's own operations and recompute the meal.
final class SavedMealEditingTests: XCTestCase {
    private var directory: URL!
    private let loggedAt = Date(timeIntervalSince1970: 1_791_625_800)
    private let editedAt = Date(timeIntervalSince1970: 1_791_626_000)

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("baker-saved-meal-tests/\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func service(ledger: LocalLedger? = nil) throws -> (FoodBankMealService, FoodBank, LocalLedger) {
        let bank = try testFoodBank()
        let ledger = ledger ?? LocalLedger(directory: directory)
        let now = editedAt
        return (FoodBankMealService(ledger: ledger, bank: { bank }, now: { now }), bank, ledger)
    }

    private func selection(_ bank: FoodBank, _ id: String, _ label: String, _ quantity: Double) throws -> FoodSelection {
        let food = try XCTUnwrap(bank.food(id: id))
        let portion = try XCTUnwrap(food.portions.first { $0.label == label })
        return FoodSelection(id: "\(id)-line", food: food, portion: portion, quantity: quantity)
    }

    /// Rice (1 cup, 158 g) and a banana (1 medium, 118 g), saved from search.
    private func savedSearchMeal() async throws -> (FoodBankMealService, FoodBank, LocalLedger, String) {
        let (service, bank, ledger) = try service()
        let meal = try await service.save([try selection(bank, "fdc:rice", "1 cup", 1),
                                           try selection(bank, "fdc:banana", "1 medium", 1)],
                                          id: "m", day: "2026-10-10", loggedAt: loggedAt)
        return (service, bank, ledger, meal.id)
    }

    private func stored(_ ledger: LocalLedger, _ id: String) async throws -> LedgerMeal {
        let store = try await ledger.open()
        let meal = await store.meal(id: id)
        return try XCTUnwrap(meal)
    }

    @MainActor
    func testDraftCommitsItemsNameAndTimeTogetherAndRejectsAStaleSnapshot() async throws {
        let (service, bank, ledger, id) = try await savedSearchMeal()
        let ops = service.savedMealOperations(mealID: id)
        let original = try await stored(ledger, id)
        let library = FoodLibrary(bank: bank)
        var loadedLibrary: FoodLibrary?
        let draft = SavedMealDraft(meal: original, library: { loadedLibrary })
        XCTAssertFalse(draft.canAdd)
        loadedLibrary = library
        XCTAssertTrue(draft.canAdd)
        draft.setGrams(200, for: original.items[0].id)
        draft.remove(id: original.items[1].id)
        XCTAssertEqual(draft.meal.items.count, 1)
        draft.undo()
        draft.add(try selection(bank, "fdc:banana", "1 medium", 1))
        let beforeSave = try await stored(ledger, id)
        XCTAssertEqual(beforeSave, original)
        let time = loggedAt.addingTimeInterval(-60)
        let updated = try draft.submission(name: "Lunch", time: time, now: editedAt)
        let editor = SavedMealEditor(operations: ops, onEvent: { _ in })
        await editor.load()
        try await editor.commit(updated, replacing: original)
        let saved = try await stored(ledger, id)
        XCTAssertEqual(editor.contents?.meal, saved)
        XCTAssertEqual(saved.name, "Lunch")
        XCTAssertEqual(saved.createdAt, time)
        XCTAssertEqual(saved.items.count, 3)
        XCTAssertEqual(saved.items[0].grams, 200)
        XCTAssertEqual(saved.totals, LedgerMeal.totals(of: saved.items))
        do {
            _ = try await ops.commit(original, original)
            XCTFail("A stale edit must preserve the newer diary entry")
        } catch LedgerError.mealConflict(let conflictingID) {
            XCTAssertEqual(conflictingID, id)
        }
    }

    // MARK: What Edit shows

    func testEveryItemisedMealEditsInPlaceAndOnlyAQuickAddOpensAForm() {
        XCTAssertEqual(MealEditMode.mode(itemCount: 2, source: .manual), .inPlace, "a search meal is saved as manual with items")
        XCTAssertEqual(MealEditMode.mode(itemCount: 1, source: .ai), .inPlace, "a photo or described meal")
        XCTAssertEqual(MealEditMode.mode(itemCount: 0, source: .manual), .quickAdd)
        XCTAssertEqual(MealEditMode.mode(itemCount: 0, source: .ai), .none)
    }

    // MARK: Rules

    func testAWeightThatIsAHouseholdPortionSavesAsThatPortionElseAsGrams() {
        let portions = [FoodPortion(label: "1 medium", grams: 118), .hundredGrams]
        XCTAssertEqual(SavedMealEdit.serving(grams: 118, portions: portions).label, "1 medium")
        XCTAssertEqual(SavedMealEdit.serving(grams: 118, portions: portions).quantity, 1)
        let grams = SavedMealEdit.serving(grams: 125, portions: portions)
        XCTAssertEqual(grams.label, "100 g")
        XCTAssertEqual(grams.quantity, 1.25)
        XCTAssertEqual(SavedMealEdit.serving(grams: 100, portions: portions).label, "100 g", "100 g is grams, not a household portion")
    }

    func testReweighingRecomputesFromStoredValuesAndMarksTheItemCorrected() async throws {
        let (_, _, ledger, id) = try await savedSearchMeal()
        let meal = try await stored(ledger, id)
        let edited = try SavedMealEdit.reweighing(meal, itemID: "m-1", grams: 200, portions: [FoodPortion(label: "1 medium", grams: 118)],
                                                  at: editedAt)
        let banana = edited.items[1]
        XCTAssertEqual(banana.grams, 200)
        XCTAssertEqual(banana.servingLabel, "100 g")
        XCTAssertEqual(banana.servingQuantity, 2)
        XCTAssertEqual(banana.gramsSource, SavedMealEdit.correctedGramsSource)
        XCTAssertEqual(banana.totals.calories, 178)
        XCTAssertEqual(banana.nutrients?[.potassium], 716)
        XCTAssertEqual(edited.totals, LedgerMeal.totals(of: edited.items))
        XCTAssertEqual(edited.items[0], meal.items[0], "the other item is untouched")
        XCTAssertEqual(edited.portionDescription, "358 g", "an automatic weight follows the items")
        XCTAssertEqual(edited.name, meal.name)
        XCTAssertEqual(edited.updatedAt, editedAt)
        XCTAssertThrowsError(try SavedMealEdit.reweighing(meal, itemID: "m-1", grams: 0, portions: [], at: editedAt))
        XCTAssertThrowsError(try SavedMealEdit.reweighing(meal, itemID: "nope", grams: 10, portions: [], at: editedAt)) {
            XCTAssertEqual($0 as? SavedMealEdit.Failure, .itemNotFound("nope"))
        }
    }

    func testReplacingKeepsTheWeightAndWhatTheModelSaidAndRenamesAGeneratedName() async throws {
        let (_, bank, ledger, id) = try await savedSearchMeal()
        var meal = try await stored(ledger, id)
        let said = PerceivedItem(description: "rice", grams: 150, household: nil, confidence: 0.8)
        meal.items[0].perceived = said
        let oil = try XCTUnwrap(bank.food(id: "fdc:oil"))
        let edited = try SavedMealEdit.replacing(meal, itemID: "m-0", with: oil, at: editedAt)
        let item = edited.items[0]
        XCTAssertEqual(item.id, "m-0")
        XCTAssertEqual(item.foodId, "fdc:oil")
        XCTAssertEqual(item.name, oil.name)
        XCTAssertEqual(item.grams, 158, "Change food keeps the weight")
        XCTAssertEqual(item.servingLabel, "100 g")
        XCTAssertEqual(item.servingQuantity, 1.58)
        XCTAssertEqual(item.totals.calories, 1397)
        XCTAssertEqual(item.perceived, said)
        XCTAssertEqual(item.gramsSource, meal.items[0].gramsSource)
        XCTAssertEqual(edited.name, "Oil, olive + 1 more")
        XCTAssertEqual(edited.totals, LedgerMeal.totals(of: edited.items))

        // A household portion of the new food at the same weight is written as that portion.
        let banana = try XCTUnwrap(bank.food(id: "fdc:banana"))
        var plate = meal
        plate.items[0].grams = 150
        XCTAssertEqual(try SavedMealEdit.replacing(plate, itemID: "m-0", with: banana, at: editedAt).items[0].servingLabel, "1 cup, sliced")

        // A name the user typed stays.
        var named = meal
        named.name = "Lunch"
        XCTAssertEqual(try SavedMealEdit.replacing(named, itemID: "m-0", with: oil, at: editedAt).name, "Lunch")
    }

    func testAnalysedMealNamesFollowTheirFoods() {
        XCTAssertEqual(FoodBankMealService.reviewedMealName(names: ["Chicken thigh, roasted", "Rice, white"]), "Chicken thigh, rice")
        var analysed = LedgerMeal.fixture(items: [LedgerMealItem.fixture(name: "Chicken thigh, roasted"),
                                                  LedgerMealItem.fixture(name: "Rice, white", id: "r")])
        analysed.name = "Chicken thigh, rice"
        XCTAssertEqual(try SavedMealEdit.removing(analysed, itemID: "r", at: editedAt).name,
                       FoodBankMealService.reviewedMealName(names: ["Chicken thigh, roasted"]))
    }

    func testRemovingRecomputesAndAQuickAddHasNoItemsToChange() async throws {
        let (_, _, ledger, id) = try await savedSearchMeal()
        let meal = try await stored(ledger, id)
        let edited = try SavedMealEdit.removing(meal, itemID: "m-0", at: editedAt)
        XCTAssertEqual(edited.items.map(\.id), ["m-1"])
        XCTAssertEqual(edited.name, "Banana, raw")
        XCTAssertEqual(edited.totals, edited.items[0].totals)
        var typed = meal
        typed.items = []
        XCTAssertThrowsError(try SavedMealEdit.removing(typed, itemID: "m-0", at: editedAt)) {
            XCTAssertEqual($0 as? SavedMealEdit.Failure, .notItemised("m"))
        }
    }

    func testTheSheetFoodPreviewsTheStoredValuesWithTheKnownFoodsPortions() async throws {
        let (service, _, ledger, id) = try await savedSearchMeal()
        let meal = try await stored(ledger, id)
        let library = try await service.library()
        let food = SavedMealEdit.food(for: meal.items[1], library: library)
        XCTAssertEqual(food.id, "fdc:banana")
        XCTAssertEqual(food.per100g, meal.items[1].per100g)
        XCTAssertTrue(food.portions.contains { $0.label == "1 medium" })

        var unknown = meal.items[1]
        unknown.foodId = "fdc:gone"
        let standIn = SavedMealEdit.food(for: unknown, library: library)
        XCTAssertTrue(standIn.portions.contains(FoodPortion(label: "1 medium", grams: 118)), "a food no longer known keeps its own serving")
    }

    // MARK: Provenance

    func testDiaryFoodsCarryWhereTheyCameFrom() {
        func food(_ source: LedgerFood.Source, barcode: String? = nil) -> LedgerFood {
            LedgerFood(id: "custom:1", name: "Granola", barcode: barcode, source: source, nutrients: NutrientProfile([.energy: 400]),
                       createdAt: loggedAt, updatedAt: loggedAt)
        }
        XCTAssertEqual(MealItemSource.origin(of: food(.labelScan)), .label)
        XCTAssertEqual(MealItemSource.origin(of: food(.openFoodFacts, barcode: "1")), .barcode)
        XCTAssertEqual(MealItemSource.origin(of: food(.user, barcode: "1")), .barcode)
        XCTAssertNil(MealItemSource.origin(of: food(.user)))
        XCTAssertNil(MealItemSource.origin(of: nil))

        let stored = LedgerMealItem.fixture(name: "Granola", foodId: "custom:1")
        let item = LocalLedgerMapping.mealItem(stored, mealId: "m", customFoods: [food(.labelScan)])
        XCTAssertEqual(MealItemSource.sources(of: item, mealHasPhoto: false), [.label])
        XCTAssertEqual(MealItemSource.headline(of: [item], mealHasPhoto: false), .label)
        XCTAssertEqual(MealItemSource.sources(of: LocalLedgerMapping.mealItem(stored, mealId: "m"), mealHasPhoto: false), [.typed])
        XCTAssertEqual(MealItemSource.headline(of: [], mealHasPhoto: false, typedWhenEmpty: true), .typed, "a Quick add is typed")
        XCTAssertNil(MealItemSource.headline(of: [], mealHasPhoto: false))
    }

    // MARK: Name and time

    func testRenamingTrimsAndAnEmptyNameFallsBackToTheGeneratedOne() throws {
        let meal = LedgerMeal.fixture(items: [LedgerMealItem.fixture(name: "Rice, white, cooked", foodId: "fdc:rice"),
                                              LedgerMealItem.fixture(name: "Banana, raw", foodId: "fdc:banana", id: "b")])
        let renamed = SavedMealEdit.renaming(meal, to: "  Lunch at work \n", at: editedAt)
        XCTAssertEqual(renamed.name, "Lunch at work")
        XCTAssertEqual(renamed.updatedAt, editedAt)
        let kept = try SavedMealEdit.removing(renamed, itemID: "b", at: editedAt)
        XCTAssertEqual(kept.name, "Lunch at work", "a typed name stays through item edits")

        let cleared = SavedMealEdit.renaming(renamed, to: "   ", at: editedAt)
        XCTAssertEqual(cleared.name, FoodBankMealService.mealName(names: ["Rice, white, cooked", "Banana, raw"]))
        let followed = try SavedMealEdit.removing(cleared, itemID: "b", at: editedAt)
        XCTAssertEqual(followed.name, FoodBankMealService.mealName(names: ["Rice, white, cooked"]),
                       "the fallback is generated again, so it follows the items")

        var photo = meal
        photo.source = MealSource.ai.rawValue
        XCTAssertEqual(SavedMealEdit.renaming(photo, to: "", at: editedAt).name,
                       FoodBankMealService.reviewedMealName(names: ["Rice, white, cooked", "Banana, raw"]), "a photo meal's own form")
        var quickAdd = LedgerMeal.fixture(items: [])
        quickAdd.name = "Coffee"
        XCTAssertEqual(SavedMealEdit.renaming(quickAdd, to: "", at: editedAt), quickAdd, "nothing to generate a name from")
        XCTAssertEqual(SavedMealEdit.renaming(meal, to: meal.name, at: editedAt), meal, "the same name is not an edit")
    }

    func testTimePickerRangeEndsAtNowOrTheLastMinuteOfTheDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Dubai")!
        let meal = LedgerMeal.fixture(items: [])
        let now = meal.createdAt.addingTimeInterval(3_600)
        let range = SavedMealEdit.timeRange(of: meal.createdAt, calendar: calendar, now: now)
        XCTAssertEqual(range.lowerBound, calendar.startOfDay(for: meal.createdAt))
        XCTAssertEqual(range.upperBound, now)
        let pastDay = SavedMealEdit.timeRange(of: meal.createdAt, calendar: calendar, now: now.addingTimeInterval(7 * 86_400))
        XCTAssertEqual(calendar.dateComponents([.hour, .minute], from: pastDay.upperBound), DateComponents(hour: 23, minute: 59))
    }

    @MainActor
    func testRenameAndMoveWriteThroughTheDiaryAndTheDayReSorts() async throws {
        let (service, bank, ledger, id) = try await savedSearchMeal()
        _ = try await service.save([try selection(bank, "fdc:banana", "1 medium", 1)], id: "earlier", day: "2026-10-10",
                                   loggedAt: loggedAt.addingTimeInterval(-3_600))
        var events = 0
        let editor = SavedMealEditor(operations: service.savedMealOperations(mealID: id)) { _ in events += 1 }
        await editor.load()
        let eight = try XCTUnwrap(Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: loggedAt.addingTimeInterval(-3_600)))
        let draft = try XCTUnwrap(editor.makeDraft())
        let updated = try draft.submission(name: "Breakfast", time: eight, now: editedAt)
        try await editor.commit(updated, replacing: draft.original)
        XCTAssertEqual(events, 1)
        let saved = try await stored(ledger, id)
        XCTAssertEqual(saved.name, "Breakfast")
        XCTAssertEqual(saved.createdAt, eight)
        XCTAssertEqual(saved.day, "2026-10-10")
        XCTAssertEqual(editor.contents?.meal, saved)
        let store = try await ledger.open()
        let order = await store.meals(on: "2026-10-10").map(\.id)
        XCTAssertEqual(order, [id, "earlier"], "the day re-sorts by the new time")
    }

    @MainActor
    func testOpeningShowsTheMealBeforeTheLibraryArrives() async throws {
        let meal = LedgerMeal.fixture(items: [LedgerMealItem.fixture(name: "Rice, white, cooked", foodId: "fdc:rice"),
                                              LedgerMealItem.fixture(name: "Banana, raw", foodId: "fdc:banana", id: "b")])
        let gate = LibraryGate()
        let bank = try testFoodBank()
        var operations = SavedMealOperations.inMemory(meal, library: { FoodLibrary(bank: bank) })
        operations.library = { await gate.wait(); return FoodLibrary(bank: bank) }
        let editor = SavedMealEditor(operations: operations) { _ in }
        let loading = Task { await editor.load() }
        for _ in 0..<200 where editor.items.isEmpty { await Task.yield() }
        XCTAssertEqual(editor.items.map(\.id), ["i", "b"], "the rows are there before the library is read")
        XCTAssertFalse(editor.items[1].selection?.food.portions.contains { $0.label == "1 medium" } ?? true,
                       "the item's own serving until then")
        await gate.open()
        await loading.value
        XCTAssertTrue(editor.items[1].selection?.food.portions.contains { $0.label == "1 medium" } ?? false,
                      "then the library food's portions")
    }
}

extension LedgerMealItem {
    static func fixture(name: String, foodId: String? = "fdc:rice", id: String = "i", grams: Double = 100) -> LedgerMealItem {
        let per100g = NutritionValues(calories: 130, protein: 2.4, carbs: 28.2, fat: 0.3)
        return LedgerMealItem(id: id, foodId: foodId, name: name, portionBucket: nil, grams: grams, gramsSource: "user",
                              per100g: per100g, totals: LedgerMealItem.totals(per100g: per100g, grams: grams), confidence: nil,
                              servingLabel: "100 g", servingQuantity: grams / 100)
    }
}

extension LedgerMeal {
    static func fixture(items: [LedgerMealItem]) -> LedgerMeal {
        LedgerMeal(id: "fixture", day: "2026-10-10", createdAt: Date(timeIntervalSince1970: 1_791_625_800),
                   updatedAt: Date(timeIntervalSince1970: 1_791_625_800), mealType: "lunch", source: "manual",
                   name: FoodBankMealService.mealName(names: items.map(\.name)),
                   totals: LedgerMeal.totals(of: items), items: items,
                   provenance: LedgerProvenance(calculator: .device, catalogVersions: CatalogVersions(
                       nutritionDataVersion: "t", portionModelVersion: "t", promptSchemaVersion: "none")))
    }
}

private actor LibraryGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}
