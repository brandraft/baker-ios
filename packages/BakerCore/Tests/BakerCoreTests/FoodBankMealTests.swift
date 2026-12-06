import Foundation
import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

/// A small bank with the bundled format's shape, so service tests do not parse 4 MB.
func testFoodBank() throws -> FoodBank {
    try FoodBank(foods: [
        Food(id: "fdc:rice", name: "Rice, white, cooked", aliases: ["rice"], category: "Grains", source: "usda_fdc_fndds",
             nutrients: NutrientProfile([.energy: 130, .protein: 2.4, .carbs: 28.2, .fat: 0.3, .potassium: 35, .iron: 0.2]),
             portions: [FoodPortion(label: "1 cup", grams: 158), .hundredGrams]),
        Food(id: "fdc:banana", name: "Banana, raw", aliases: ["banana"], category: "Fruits", source: "usda_fdc_foundation",
             nutrients: NutrientProfile([.energy: 89, .protein: 1.1, .carbs: 22.8, .fat: 0.3, .potassium: 358]),
             portions: [FoodPortion(label: "1 medium", grams: 118), FoodPortion(label: "1 cup, sliced", grams: 150)]),
        Food(id: "fdc:oil", name: "Oil, olive", aliases: ["olive oil"], category: "Fats", source: "usda_fdc_sr_legacy",
             nutrients: NutrientProfile([.energy: 884, .fat: 100]),
             portions: [FoodPortion(label: "1 tbsp", grams: 13.5)]),
    ], dataVersion: "foodbank-test-1")
}

final class FoodBankMealTests: XCTestCase {
    private var directory: URL!
    private let utc = TimeZone(secondsFromGMT: 0)!
    private func day(_ date: Date) -> String { LedgerDay.string(for: date, timeZone: utc) }
    private let loggedAt = Date(timeIntervalSince1970: 1_791_625_800)

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("baker-foodbank-tests/\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func service(ledger: LocalLedger? = nil, now: Date = Date(timeIntervalSince1970: 1_791_626_000)) throws -> (FoodBankMealService, FoodBank) {
        let bank = try testFoodBank()
        return (FoodBankMealService(ledger: ledger ?? LocalLedger(directory: directory), bank: { bank }, now: { now }, timeZone: utc), bank)
    }

    private func selection(_ bank: FoodBank, _ id: String, _ label: String, _ quantity: Double) throws -> FoodSelection {
        let food = try XCTUnwrap(bank.food(id: id))
        let portion = try XCTUnwrap(food.portions.first { $0.label == label })
        return FoodSelection(id: "\(id)-line", food: food, portion: portion, quantity: quantity)
    }

    @MainActor
    func testImportedStaplePlusAndAgainAfterRemoval() async throws {
        let ledger = LocalLedger(directory: directory)
        let store = try await ledger.open()
        // Often ranks the 90 days before now, so the clock sits just after the imported days.
        let (service, _) = try service(ledger: ledger, now: Date(timeIntervalSince1970: 1_956_816_000)) // 2032-01-04 08:00 UTC
        let csv = """
        Date,Time,Food Name,Serving Size,Serving Qty,Serving Weight (g),Calories (kcal),Fat (g),Carbs (g),Protein (g)
        2032-01-01,08:00,Rye,piece,1,25,50,1,8,2
        2032-01-02,08:00,Rye,piece,2,50,200,4,32,8
        """
        let plan = MacroFactorPlan(try MacroFactorFoodLog.parse(Data(csv.utf8)), document: .empty)
        try await store.importMacroFactor(plan)
        let library = try await service.library()
        let recent = try XCTUnwrap(library.recents().first)
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, _ in throw FoodBankMealError.invalidSelection })
        model.add(FoodSelection.remembered(recent.lastServing, of: recent.food))
        XCTAssertEqual(model.basket.first?.quantity, 2)
        XCTAssertEqual(model.basket.first?.portion.label, "1 piece")
        XCTAssertEqual(model.basketGrams, 100)

        var edited = try XCTUnwrap(plan.foods.first)
        edited.portions = [.init(label: "1 piece", grams: 25)]
        try await store.upsertCustomFood(edited)
        let refreshed = try await service.library()
        let result = try XCTUnwrap(refreshed.recents().first)
        XCTAssertEqual(FoodSelection.remembered(result.lastServing, of: result.food).grams, 100)

        let original = try XCTUnwrap(plan.meals.last)
        _ = try await service.repeatMeal(original.id, id: "my-copy", day: "2032-01-03", loggedAt: loggedAt)
        try await store.removeMacroFactorHistory()
        let remaining = await store.snapshot().meals
        XCTAssertEqual(remaining.map(\.id), ["my-copy"])
        XCTAssertEqual(remaining.first?.provenance.calculator, .userEntered)
        XCTAssertEqual(remaining.first?.totals, original.totals)
    }

    func testImportedGramAndOverflowingUnitUseStandardGramPortion() {
        let imported = Food(id: "custom:mf1-grain", name: "Grain", category: "custom", source: "imported",
                            nutrients: .init([.energy: 140]))
        for serving in [FoodServing(label: "100 g", quantity: 2, grams: 150),
                        FoodServing(label: "piece", quantity: Double.leastNonzeroMagnitude, grams: 150),
                        FoodServing(label: "piece", quantity: .infinity, grams: 150)] {
            let selection = FoodSelection.remembered(serving, of: imported)
            XCTAssertEqual(selection.portion, .hundredGrams)
            XCTAssertEqual(selection.quantity, 1.5)
            XCTAssertEqual(selection.grams, 150)
        }
    }

    // MARK: Resolve

    func testSelectionScalesPer100gAndRoundsLikeTheDiary() throws {
        let rice = try selection(try testFoodBank(), "fdc:rice", "1 cup", 1.5)
        XCTAssertEqual(rice.grams, 237)
        // 130 × 2.37 = 308.1 → 308; 2.4 × 2.37 = 5.688 → 5.7; 28.2 × 2.37 = 66.834 → 66.8; 0.3 × 2.37 = 0.711 → 0.7
        XCTAssertEqual(rice.totals, NutritionValues(calories: 308, protein: 5.7, carbs: 66.8, fat: 0.7))
        XCTAssertEqual(rice.nutrients[.potassium], 82.95)
        XCTAssertNil(rice.nutrients[.sodium], "unknown stays unknown")

        let item = rice.ledgerItem(id: "m-0")
        XCTAssertEqual(item.foodId, "fdc:rice")
        XCTAssertEqual(item.servingLabel, "1 cup")
        XCTAssertEqual(item.servingQuantity, 1.5)
        XCTAssertEqual(item.grams, 237)
        XCTAssertEqual(item.per100g, NutritionValues(calories: 130, protein: 2.4, carbs: 28.2, fat: 0.3))
        XCTAssertEqual(item.nutrientsPer100g?[.iron], 0.2)
        XCTAssertEqual(item.totals, rice.totals)
    }

    func testRepeatCopiesStoredPortionsAndIsIdempotent() async throws {
        let (service, bank) = try service()
        let line = try selection(bank, "fdc:rice", "1 cup", 1.5)
        let original = try await service.save([line], id: "original", day: day(loggedAt), loggedAt: loggedAt)
        let later = loggedAt.addingTimeInterval(120)
        let copy = try await service.repeatMeal(original.id, id: "repeat", day: day(later), loggedAt: later)
        let retry = try await service.repeatMeal(original.id, id: "repeat", day: day(later), loggedAt: later)
        XCTAssertEqual(copy, retry)
        XCTAssertEqual(copy.totals, original.totals)
        let library = try await service.library()
        XCTAssertEqual(library.recentMeals.map(\.id), [copy.id], "Again shows a meal logged twice once, the newest")
    }

    func testAgainKeepsTheNewestMealOfEachIdentity() async throws {
        let (service, bank) = try service()
        let rice = try selection(bank, "fdc:rice", "1 cup", 1)
        _ = try await service.save([rice], id: "a", day: day(loggedAt), loggedAt: loggedAt)
        _ = try await service.save([rice], id: "b", day: day(loggedAt), loggedAt: loggedAt.addingTimeInterval(60))
        let banana = try selection(bank, "fdc:banana", "1 medium", 1)
        _ = try await service.save([banana], id: "c", day: day(loggedAt), loggedAt: loggedAt.addingTimeInterval(30))
        let library = try await service.library()
        XCTAssertEqual(library.recentMeals.map(\.id), ["b", "c"])
    }

    func testFiveLunchesOfDifferentWeightsRepeatTheNewestPortions() async throws {
        let ledger = LocalLedger(directory: directory)
        let (service, bank) = try service(ledger: ledger)
        let weights = [150, 155, 165, 170, 185]
        for (index, weight) in weights.enumerated() {
            let date = loggedAt.addingTimeInterval(Double(index - 4) * 86_400)
            let rice = try selection(bank, "fdc:rice", "100 g", Double(weight) / 100)
            let banana = try selection(bank, "fdc:banana", "1 medium", 1)
            _ = try await service.save([rice, banana], id: "lunch-\(index)", day: day(date), loggedAt: date)
        }
        let library = try await service.library()
        XCTAssertEqual(library.recentMeals.map(\.id), ["lunch-4"])
        let tile = try XCTUnwrap(library.recentMeals.first)
        _ = try await service.repeatMeal(tile.id, id: "repeat", day: day(loggedAt), loggedAt: loggedAt)
        let repeated = try await ledger.open().meal(id: "repeat")
        XCTAssertEqual(repeated?.items.map(\.grams), [185, 118])
    }

    @MainActor
    func testMealTimeMovesTheSavedMealEarlier() async throws {
        let ledger = LocalLedger(directory: directory)
        let (service, bank) = try service(ledger: ledger)
        let model = FoodLogModel(service: service, day: day(loggedAt), loggedAt: loggedAt)
        await model.load()
        model.add(try selection(bank, "fdc:rice", "1 cup", 1))
        model.selectMinutesAgo(45)
        XCTAssertEqual(model.minutesAgo, 0, "only the offered times")
        model.selectMinutesAgo(30)
        let result = await model.save()
        let saved = try XCTUnwrap(result)
        let stored = try await ledger.open().meal(id: saved.id)
        XCTAssertEqual(stored?.createdAt, loggedAt.addingTimeInterval(-1_800))
    }

    @MainActor
    func testMealTimeSupportsArbitraryClockClampedToDayAndRestoresPresets() async throws {
        let ledger = LocalLedger(directory: directory)
        let (service, bank) = try service(ledger: ledger)
        let today = LedgerDay.string(for: loggedAt)
        let yesterday = try XCTUnwrap(YouDates.adding(-1, to: today))
        let model = FoodLogModel(service: service, day: today, loggedAt: loggedAt, today: today)
        await model.load()
        model.add(try selection(bank, "fdc:rice", "1 cup", 1))

        // Arbitrary time earlier today clears the preset and saves that exact timestamp.
        let earlier = loggedAt.addingTimeInterval(-4_500) // 1h 15m before loggedAt
        model.selectTime(earlier, now: loggedAt)
        XCTAssertNil(model.minutesAgo)
        XCTAssertEqual(model.loggedAt, earlier)

        // Future time on today clamps to now.
        let future = loggedAt.addingTimeInterval(3_600)
        model.selectTime(future, now: loggedAt)
        XCTAssertNil(model.minutesAgo)
        XCTAssertEqual(model.loggedAt, loggedAt)

        // Lower bound clamps to 00:00 of the destination day.
        let beforeMidnight = Calendar.current.startOfDay(for: loggedAt).addingTimeInterval(-600)
        model.selectTime(beforeMidnight, now: loggedAt)
        XCTAssertNil(model.minutesAgo)
        XCTAssertEqual(model.loggedAt, Calendar.current.startOfDay(for: loggedAt))

        // Selecting a preset restores relative offset from the sheet's opening time.
        model.selectMinutesAgo(30)
        XCTAssertEqual(model.minutesAgo, 30)
        XCTAssertEqual(model.loggedAt, loggedAt.addingTimeInterval(-1_800))

        // On a past day, timeRange spans the full day up to 23:59:59 (not clamped to today's clock).
        model.selectDay(yesterday, now: loggedAt)
        let range = model.timeRange(now: loggedAt)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let lateYesterday = try XCTUnwrap(calendar.date(bySettingHour: 23, minute: 59, second: 30, of: range.lowerBound))
        XCTAssertTrue(range.contains(lateYesterday), "final minute timestamps must remain inside range")
        model.selectTime(lateYesterday, now: loggedAt)
        XCTAssertNil(model.minutesAgo)
        XCTAssertEqual(model.loggedAt, lateYesterday)

        let result = await model.save()
        let saved = try XCTUnwrap(result)
        let stored = try await ledger.open().meal(id: saved.id)
        XCTAssertEqual(stored?.day, yesterday)
        XCTAssertEqual(stored?.createdAt, lateYesterday)
    }

    @MainActor
    func testTimeRangeAnchorsToDestinationDayInExplicitTimeZoneAndFixtureClock() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let lateNight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 4, day: 12, hour: 23, minute: 59, second: 30)))
        let (service, _) = try service()
        let model = FoodLogModel(
            moment: FoodLogMoment(day: "2026-04-12", time: lateNight),
            today: "2026-04-12",
            loadLibrary: { try await service.library() },
            saveMeal: { selections, id, moment in try await service.save(selections, id: id, day: moment.day, loggedAt: moment.time) }
        )
        // With a different live `now` (fixture / midnight rollover), ceiling caps at `timeBeforeOffset`.
        let nextDayNow = lateNight.addingTimeInterval(3_600)
        let range = model.timeRange(now: nextDayNow, timeZone: zone)
        XCTAssertTrue(range.contains(lateNight))
        XCTAssertEqual(range.upperBound, lateNight)
        model.selectTime(nextDayNow, now: nextDayNow, timeZone: zone)
        XCTAssertEqual(model.loggedAt, lateNight)
    }

    @MainActor
    func testSelectTimeIsIgnoredOnceSavedAndAllRecipeResultsExceedShelfCap() async throws {
        let (service, bank) = try service()
        for index in 1...10 {
            let line = try selection(bank, "fdc:rice", "1 cup", 1)
            var draft = RecipeDraft(basket: [line])
            draft.name = "Recipe \(index)"
            _ = try await service.saveRecipe(draft)
        }
        let model = FoodLogModel(service: service, day: day(loggedAt), loggedAt: loggedAt, today: day(loggedAt))
        await model.load()
        XCTAssertEqual(model.recipeShelf.count, 8)
        XCTAssertEqual(model.allRecipeResults.count, 10)

        model.add(try selection(bank, "fdc:rice", "1 cup", 1))
        _ = await model.save()
        let savedTime = model.loggedAt
        model.selectTime(savedTime.addingTimeInterval(-1_800), now: loggedAt)
        XCTAssertEqual(model.loggedAt, savedTime, "locked save state rejects time changes")
    }

    @MainActor
    func testRepeatChangesOnlyTheCopyAndKeepsTheAdjustedClockAcrossDays() async throws {
        let ledger = LocalLedger(directory: directory)
        let (service, bank) = try service(ledger: ledger)
        let today = LedgerDay.string(for: loggedAt)
        let yesterday = try XCTUnwrap(YouDates.adding(-1, to: today))
        let previous = MealEntryDate.initialDate(selectedDay: yesterday, now: loggedAt)
        let storedFood = LedgerFood(id: "custom:breakfast", name: "Breakfast loaf", source: .user,
                                   nutrients: NutrientProfile([.energy: 220, .protein: 6]),
                                   portions: [FoodPortion(label: "1 slice", grams: 33)], createdAt: previous, updatedAt: previous)
        try await service.saveCustomFood(storedFood)
        let slice = FoodSelection(food: FoodLibrary.food(storedFood), portion: storedFood.portions[0], quantity: 1.5)
        let second = try selection(bank, "fdc:rice", "1 cup", 1)
        let breakfast = try await service.save([slice, second], id: "breakfast", day: yesterday, loggedAt: previous, mealType: .breakfast)
        try await service.deleteCustomFood(id: storedFood.id)
        let store = try await ledger.open()
        let original = await store.meal(id: breakfast.id)
        let model = FoodLogModel(service: service, day: today, loggedAt: loggedAt, today: today)
        await model.load()
        XCTAssertEqual(model.destinationDay, today)
        XCTAssertTrue(model.editAndRepeat(breakfast))
        XCTAssertFalse(model.editAndRepeat(breakfast))
        XCTAssertEqual(model.basket.first?.grams, 49.5)
        XCTAssertEqual(model.basket.first?.portion.label, "1 slice")
        var changed = try XCTUnwrap(model.basket.first)
        changed.quantity = 2
        model.updateBasketLine(changed)
        let destination = try XCTUnwrap(YouDates.adding(-2, to: today))
        model.selectMinutesAgo(30)
        let expectedClock = Calendar.current.dateComponents([.hour, .minute], from: model.loggedAt)
        model.selectDay(yesterday)
        XCTAssertEqual(model.destinationCalories, breakfast.totals.calories)
        model.selectDay(destination)
        XCTAssertEqual(model.destinationCalories, 0)
        let result = await model.save()
        let saved = try XCTUnwrap(result)
        let stored = await store.meal(id: saved.id)
        let copy = try XCTUnwrap(stored)
        XCTAssertEqual(copy.day, destination)
        XCTAssertEqual(LedgerDay.string(for: copy.createdAt), copy.day)
        XCTAssertEqual(Calendar.current.dateComponents([.hour, .minute], from: copy.createdAt), expectedClock)
        XCTAssertEqual(copy.items.map(\.grams), [66, second.grams])
        XCTAssertEqual(copy.provenance.calculator, .device)
        let sourceAfter = await store.meal(id: breakfast.id)
        XCTAssertEqual(original, sourceAfter)
    }

    @MainActor
    func testAgainUsesDestinationAndEditedClockAndRejectsFutureDates() async throws {
        let (service, bank) = try service()
        let today = LedgerDay.string(for: loggedAt)
        let yesterday = try XCTUnwrap(YouDates.adding(-1, to: today))
        let existing = try await service.save([selection(bank, "fdc:rice", "1 cup", 1)], id: "usual", day: today, loggedAt: loggedAt)
        let model = FoodLogModel(service: service, day: today, loggedAt: loggedAt, today: today)
        model.selectDay(try XCTUnwrap(YouDates.adding(1, to: today)))
        XCTAssertEqual(model.destinationDay, today)
        model.selectMinutesAgo(60)
        model.selectDay(yesterday)
        let copied = await model.repeatMeal(existing)
        let copy = try XCTUnwrap(copied)
        XCTAssertEqual(copy.dailyLogId, yesterday)
        let timestamp = try XCTUnwrap(BakerTimestamp.date(from: copy.createdAt))
        XCTAssertEqual(timestamp, model.loggedAt)
        XCTAssertEqual(LedgerDay.string(for: timestamp), yesterday)
        let midnight = Calendar.current.startOfDay(for: loggedAt)
        model.selectDay(today, now: midnight)
        XCTAssertEqual(model.loggedAt, midnight)
        model.selectMinutesAgo(120)
        XCTAssertEqual(model.loggedAt, midnight)
    }

    @MainActor
    func testMovingOntoSpringForwardDaySavesOnThatDay() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let source = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-09T06:30:00Z"))
        let (service, bank) = try service()
        let model = FoodLogModel(service: service, day: "2026-03-09", loggedAt: source, today: "2026-03-09")
        model.selectDay("2026-03-08", now: source, timeZone: zone)
        model.add(try selection(bank, "fdc:rice", "1 cup", 1))
        let result = await model.save()
        let meal = try XCTUnwrap(result)
        let timestamp = try XCTUnwrap(BakerTimestamp.date(from: meal.createdAt))
        XCTAssertEqual(meal.dailyLogId, "2026-03-08")
        XCTAssertEqual(LedgerDay.string(for: timestamp, timeZone: zone), meal.dailyLogId)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        XCTAssertEqual(calendar.component(.hour, from: timestamp), 3)
    }

    @MainActor
    func testOpenLogKeepsLateClockWhenMidnightPasses() throws {
        let (service, _) = try service()
        let today = LedgerDay.string(for: loggedAt)
        let calendar = Calendar.current
        let late = try XCTUnwrap(calendar.date(bySettingHour: 23, minute: 55, second: 0, of: loggedAt))
        let next = late.addingTimeInterval(600)
        let model = FoodLogModel(service: service, day: today, loggedAt: late, today: today)
        model.selectDay(try XCTUnwrap(YouDates.adding(-1, to: today)), now: late)
        model.selectDay(today, now: next)
        XCTAssertEqual(model.loggedAt, late)
    }

    func testSelectionValidityAndDefaults() throws {
        let bank = try testFoodBank()
        let banana = try XCTUnwrap(bank.food(id: "fdc:banana"))
        XCTAssertEqual(FoodSelection.defaultSelection(of: banana).portion.label, "1 medium")
        let portions = [FoodPortion(label: "1 cup", grams: 224), FoodPortion(label: "1 tablespoon", grams: 14), FoodPortion(label: "1 serving", grams: 14)]
        let oil = Food(id: "fdc:o", name: "Olive oil", category: "Fats", source: "usda_fdc_fndds", nutrients: NutrientProfile([.energy: 884]), portions: portions)
        XCTAssertEqual(FoodSelection.defaultPortion(of: oil).label, "1 tablespoon", "the standard serving, by its household name")
        var rice = oil
        rice.portions = [.hundredGrams, FoodPortion(label: "1 cup, cooked", grams: 158), FoodPortion(label: "1 serving", grams: 118)]
        XCTAssertEqual(FoodSelection.defaultPortion(of: rice).label, "1 serving")
        rice.portions = [.hundredGrams]
        XCTAssertEqual(FoodSelection.defaultPortion(of: rice), .hundredGrams)
        for quantity in [0, -1, .infinity, .nan, 50] {
            XCTAssertFalse(FoodSelection(food: banana, portion: FoodPortion(label: "1 medium", grams: 118), quantity: quantity).isValid, "\(quantity)")
        }
        XCTAssertTrue(FoodSelection(food: banana, portion: .hundredGrams, quantity: 0.25).isValid)

        let remembered = FoodSelection.remembered(FoodServing(label: "1 cup, sliced", quantity: 2, grams: 300), of: banana)
        XCTAssertEqual(remembered.portion.label, "1 cup, sliced")
        XCTAssertEqual(remembered.quantity, 2)
        let gone = FoodSelection.remembered(FoodServing(label: "1 large", quantity: 1, grams: 136), of: banana)
        XCTAssertEqual(gone.portion, .hundredGrams)
        XCTAssertEqual(gone.grams, 136)
    }

    // MARK: Save

    func testSavesAMultiItemMealWithProvenanceAndServings() async throws {
        let (service, bank) = try service()
        let lines = [try selection(bank, "fdc:rice", "1 cup", 1), try selection(bank, "fdc:oil", "1 tbsp", 2),
                     try selection(bank, "fdc:banana", "1 medium", 1)]
        let meal = try await service.save(lines, id: "meal", day: day(loggedAt), loggedAt: loggedAt, mealType: .lunch)

        XCTAssertEqual(meal.name, "Rice, white, cooked + 2 more")
        XCTAssertEqual(meal.source, .manual)
        XCTAssertEqual(meal.mealType, .lunch)
        XCTAssertEqual(meal.portionDescription, "303 g")
        // rice 1 cup 205 kcal; oil 27 g 239 kcal (238.68); banana 105 kcal (105.02)
        XCTAssertEqual(meal.totals.calories, 205 + 239 + 105)

        let stored = try await LedgerStore(directory: directory).snapshot().meals
        let entry = try XCTUnwrap(stored.first)
        XCTAssertEqual(entry.items.map(\.foodId), ["fdc:rice", "fdc:oil", "fdc:banana"])
        XCTAssertEqual(entry.items.map(\.id), ["meal-0", "meal-1", "meal-2"])
        XCTAssertEqual(entry.items.map(\.servingLabel), ["1 cup", "1 tbsp", "1 medium"])
        XCTAssertEqual(entry.provenance.calculator, .device)
        XCTAssertEqual(entry.provenance.catalogVersions?.nutritionDataVersion, "foodbank-test-1")
        XCTAssertEqual(entry.totals, LedgerMeal.totals(of: entry.items))

        let items = try await service.savedMeal("meal").items
        XCTAssertEqual(items.first?.servingLabel, "1 cup")
        XCTAssertEqual(items.first?.servingQuantity, 1)
        XCTAssertEqual(items.first?.ingredientId, "fdc:rice")
    }

    func testSingleItemMealUsesTheFoodName() async throws {
        let (service, bank) = try service()
        let meal = try await service.save([try selection(bank, "fdc:banana", "1 medium", 2)], id: "one", day: day(loggedAt), loggedAt: loggedAt)
        XCTAssertEqual(meal.name, "Banana, raw")
        XCTAssertEqual(meal.mealType, .snack)
    }

    func testRejectsEmptyOrInvalidMealsAndInvalidDays() async throws {
        let (service, bank) = try service()
        var heavy = try selection(bank, "fdc:rice", "1 cup", 1)
        heavy.quantity = 40
        for (lines, day) in [([FoodSelection](), day(loggedAt)), ([heavy], day(loggedAt)), ([try selection(bank, "fdc:rice", "1 cup", 1)], "10/10/2026")] {
            do {
                _ = try await service.save(lines, id: "bad", day: day, loggedAt: loggedAt)
                XCTFail("saved \(lines.count) lines on \(day)")
            } catch {}
        }
        let meals = try await LedgerStore(directory: directory).snapshot().meals
        XCTAssertTrue(meals.isEmpty)
    }

    func testRetriesAreIdempotentConflictsAreRefusedAndDeletedMealsStayDeleted() async throws {
        let ledger = LocalLedger(directory: directory)
        let (service, bank) = try service(ledger: ledger)
        let rice = try selection(bank, "fdc:rice", "1 cup", 1)
        let first = try await service.save([rice], id: "same", day: day(loggedAt), loggedAt: loggedAt)
        let retry = try await service.save([rice], id: "same", day: day(loggedAt), loggedAt: loggedAt)
        XCTAssertEqual(first, retry)
        do {
            _ = try await service.save([try selection(bank, "fdc:rice", "1 cup", 2)], id: "same", day: day(loggedAt), loggedAt: loggedAt)
            XCTFail("a different retry overwrote saved nutrition")
        } catch { XCTAssertEqual(error as? LocalLedgerError, .mealConflict("same")) }
        try await ledger.open().deleteMeal(id: "same")
        do {
            _ = try await service.save([rice], id: "same", day: day(loggedAt), loggedAt: loggedAt)
            XCTFail("retry resurrected a deleted meal")
        } catch { XCTAssertEqual(error as? LedgerError, .mealDeleted("same")) }
    }

    func testCorrectionRecomputesFromStoredValuesAndDirectEditsReplaceProvenance() async throws {
        let ledger = LocalLedger(directory: directory)
        let (service, bank) = try service(ledger: ledger)
        let meals = LocalLedgerMealService(ledger: ledger)
        let saved = try await service.save([try selection(bank, "fdc:rice", "1 cup", 1)], id: "rice", day: day(loggedAt), loggedAt: loggedAt)
        let rice = try XCTUnwrap(bank.food(id: "fdc:rice"))
        let ops = service.savedMealOperations(mealID: saved.id)
        let original = try await ops.load().meal
        let updated = try SavedMealEdit.reweighing(original, itemID: "rice-0", grams: 316, portions: rice.portions, at: loggedAt)
        let committed = try await ops.commit(updated, original)
        let corrected = LocalLedgerMapping.meal(committed, photoURL: nil)
        XCTAssertEqual(corrected.totals.calories, 411)
        let correctedEntry = try await ledger.open().meal(id: "rice")
        let item = try XCTUnwrap(correctedEntry?.items.first)
        XCTAssertEqual(item.gramsSource, SavedMealEdit.correctedGramsSource)
        XCTAssertEqual(item.nutrients?[.potassium], 110.6)

        var edited = corrected
        edited.totals.calories = 300
        _ = try await meals.updateMeal(edited)
        let editedEntry = try await ledger.open().meal(id: "rice")
        let entry = try XCTUnwrap(editedEntry)
        XCTAssertEqual(entry.provenance.calculator, .userEntered)
        XCTAssertTrue(entry.items.isEmpty)
    }

    // MARK: Library

    func testHistoryCountsFoodsAndRemembersTheLastServing() async throws {
        let ledger = LocalLedger(directory: directory)
        let bank = try testFoodBank()
        var clock = Date(timeIntervalSince1970: 1_791_000_000)
        let first = FoodBankMealService(ledger: ledger, bank: { bank }, now: { [clock] in clock }, timeZone: utc)
        _ = try await first.save([try selection(bank, "fdc:rice", "1 cup", 1), try selection(bank, "fdc:banana", "1 medium", 1)],
                                 id: "a", day: day(clock), loggedAt: clock)
        clock += 86_400
        let second = FoodBankMealService(ledger: ledger, bank: { bank }, now: { [clock] in clock }, timeZone: utc)
        _ = try await second.save([try selection(bank, "fdc:rice", "100 g", 2.5)], id: "b", day: day(clock), loggedAt: clock)
        // An older diary item from the retired catalog is ignored by recents.
        let store = try await ledger.open()
        let saved = await store.meal(id: "a")
        var legacy = try XCTUnwrap(saved)
        legacy.id = "legacy"
        legacy.items = [legacy.items[0]]
        legacy.items[0].foodId = "seed:basmati-rice-cooked"
        legacy.items[0].servingLabel = nil
        legacy.items[0].id = "legacy-0"
        try await store.save(legacy)

        let library = try await second.library()
        XCTAssertEqual(library.history["fdc:rice"]?.count, 2)
        XCTAssertEqual(library.history["fdc:rice"]?.lastServing, FoodServing(label: "100 g", quantity: 2.5, grams: 250))
        XCTAssertEqual(library.history["fdc:banana"]?.count, 1)
        XCTAssertEqual(library.history["seed:basmati-rice-cooked"]?.lastServing, FoodServing(label: "100 g", quantity: 1.58, grams: 158))
        XCTAssertEqual(library.recents().map(\.food.id), ["fdc:rice", "fdc:banana"])
        XCTAssertEqual(library.recents().first?.lastServing?.quantity, 2.5)
        XCTAssertEqual(library.search("rice").first?.food.id, "fdc:rice")
    }

    func testCustomFoodsAreSearchedWithTheSameFoldingAndCanBeLogged() async throws {
        let ledger = LocalLedger(directory: directory)
        let (service, _) = try service(ledger: ledger)
        let custom = LedgerFood(id: "custom:1", name: "Crème brûlée", brand: "Maison", source: .user,
                                nutrients: NutrientProfile([.energy: 300, .protein: 4, .carbs: 30, .fat: 18]),
                                portions: [FoodPortion(label: "1 ramekin", grams: 120)], createdAt: loggedAt, updatedAt: loggedAt)
        try await service.saveCustomFood(custom)

        let library = try await service.library()
        XCTAssertEqual(library.search("CREME brulee").first?.food.id, "custom:1")
        XCTAssertEqual(library.search("creme bru").first?.food.id, "custom:1", "the last term is a prefix")
        XCTAssertEqual(library.search("maison").first?.food.id, "custom:1", "brand matches")
        XCTAssertTrue(library.search("rice").contains { $0.food.id == "fdc:rice" })
        let food = try XCTUnwrap(library.food(id: "custom:1"))
        XCTAssertEqual(food.portions.map(\.label), ["100 g", "1 ramekin"])

        _ = try await service.save([FoodSelection(food: food, portion: food.portions[1], quantity: 1)], id: "dessert", day: day(loggedAt), loggedAt: loggedAt)
        let recents = try await service.library().recents()
        XCTAssertEqual(recents.map(\.food.id), ["custom:1"])
        XCTAssertEqual(recents.first?.lastServing?.label, "1 ramekin")
    }
}
