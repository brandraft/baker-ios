import Foundation
import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

final class FoodHabitRankingTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let midnight = Date(timeIntervalSince1970: 1_791_590_400) // 2026-10-10 00:00 UTC

    private func time(daysAgo: Int = 0, hour: Int, minute: Int = 0) -> Date {
        midnight.addingTimeInterval(Double(-daysAgo * 86_400 + hour * 3_600 + minute * 60))
    }

    private func meal(_ id: String, _ date: Date, _ items: [LedgerMealItem]) -> LedgerMeal {
        var meal = LedgerMeal.fixture(items: items)
        meal.id = id
        meal.createdAt = date
        meal.updatedAt = date
        meal.day = LedgerDay.string(for: date, timeZone: utc)
        return meal
    }

    private func library(_ meals: [LedgerMeal], now: Date) throws -> FoodLibrary {
        FoodLibrary(bank: try testFoodBank(), meals: meals, now: now, timeZone: utc)
    }

    func testAgainFlipsFromBreakfastAtEightToDinnerAtNineteenThirty() throws {
        let breakfast = meal("breakfast", time(daysAgo: 1, hour: 7, minute: 30), [.fixture(name: "Banana", foodId: "fdc:banana")])
        let dinner = meal("dinner", time(daysAgo: 1, hour: 19), [.fixture(name: "Rice")])
        let meals = [dinner, breakfast]
        XCTAssertEqual(try library(meals, now: time(hour: 8)).recentMeals.map(\.id), ["breakfast", "dinner"])
        XCTAssertEqual(try library(meals, now: time(hour: 19, minute: 30)).recentMeals.map(\.id), ["dinner", "breakfast"])
    }

    func testTenBreakfastsBeatOneYesterdayOnBothShelves() throws {
        let meals = (1...10).map { day in
            meal("usual-\(day)", time(daysAgo: day, hour: 7, minute: 29), [.fixture(name: "Rice")])
        }
        let once = meal("once", time(daysAgo: 1, hour: 7, minute: 30), [.fixture(name: "Banana", foodId: "fdc:banana")])
        let ranked = try library([once] + meals.reversed(), now: time(hour: 8))
        XCTAssertEqual(ranked.recents().map(\.food.id), ["fdc:rice", "fdc:banana"])
        XCTAssertEqual(ranked.recentMeals.map(\.id), ["usual-1", "once"])
    }

    func testFiftyUsesTwoYearsAgoStayInSearchWhileFiveThisWeekFillTheShelves() throws {
        let old = (0..<50).map { meal("old-\($0)", time(daysAgo: 730 + $0, hour: 8), [.fixture(name: "Rice")]) }
        let fresh = (1...5).map { meal("new-\($0)", time(daysAgo: $0, hour: 8), [.fixture(name: "Oil", foodId: "fdc:oil")]) }
        let ranked = try library(old + fresh, now: time(hour: 8))
        XCTAssertEqual(ranked.history["fdc:rice"]?.count, 50)
        XCTAssertEqual(ranked.recents().map(\.food.id), ["fdc:oil"])
        XCTAssertEqual(ranked.recentMeals.map(\.id), ["new-1"])
    }

    func testWindowUsesNinetyLocalDiaryDaysIncludingToday() throws {
        let now = time(hour: 0, minute: 15)
        let inside = meal("inside", now, [.fixture(name: "Rice")])
        var edge = meal("edge", time(daysAgo: 89, hour: 0), [.fixture(name: "Oil", foodId: "fdc:oil")])
        var outside = meal("outside", now, [.fixture(name: "Banana", foodId: "fdc:banana")])
        // A backdated entry can carry a different diary day from its timestamp.
        outside.day = LedgerDay.string(for: time(daysAgo: 90, hour: 23), timeZone: utc)
        var tomorrow = outside
        tomorrow.id = "future"
        tomorrow.day = LedgerDay.string(for: time(daysAgo: -1, hour: 0), timeZone: utc)
        edge.updatedAt = now
        let ranked = try library([outside, inside, edge, tomorrow], now: now)
        XCTAssertEqual(ranked.recentMeals.map(\.id), ["inside", "edge"])
        XCTAssertEqual(ranked.recents().map(\.food.id), ["fdc:rice", "fdc:oil"])
    }

    func testOftenBreaksAnEqualScoreAndMealTimeByDisplayName() throws {
        let bank = try testFoodBank()
        let date = time(hour: 7)
        let apricot = LedgerFood(id: "custom:apricot", name: "apricot", source: .user,
                                 nutrients: NutrientProfile([.energy: 48]), createdAt: date, updatedAt: date)
        var toast = try XCTUnwrap(bank.food(id: "fdc:banana"))
        toast.name = "Toast"
        let renamed = try FoodBank(foods: [toast], dataVersion: "test")
        let meals = [meal("toast", date, [.fixture(name: toast.name, foodId: toast.id)]),
                     meal("apricot", date, [.fixture(name: apricot.name, foodId: apricot.id)])]
        let ranked = FoodLibrary(bank: renamed, customFoods: [apricot], meals: meals, now: time(hour: 8), timeZone: utc)
        XCTAssertEqual(ranked.recents().map(\.food.name), ["apricot", "Toast"])
        XCTAssertEqual(ranked.recentMeals.map(\.name), ["apricot", "Toast"])
    }

    func testDeletedAndRetiredFoodsDoNotConsumeOftenSlots() throws {
        let template = try XCTUnwrap(testFoodBank().food(id: "fdc:rice"))
        let foods = (0..<13).map { index in
            var food = template
            food.id = "fdc:\(index)"
            food.name = String(format: "Food %02d", index)
            return food
        }
        let date = time(hour: 8)
        let deleted = LedgerFood(id: "custom:deleted", name: "Deleted", source: .user,
                                 nutrients: template.nutrients, createdAt: date, updatedAt: date)
        let older = meal("older", time(daysAgo: 1, hour: 8), foods.map { .fixture(name: $0.name, foodId: $0.id) })
        let newer = meal("newer", date, [.fixture(name: deleted.name, foodId: deleted.id),
                                         .fixture(name: "Retired", foodId: "seed:retired")])
        let ranked = FoodLibrary(bank: try FoodBank(foods: foods, dataVersion: "test"), customFoods: [deleted],
                                 meals: [older, newer], now: date, timeZone: utc)
        XCTAssertEqual(ranked.recents().first?.food.id, deleted.id)
        XCTAssertEqual(ranked.removingCustomFood(id: deleted.id).recents().map(\.food.id),
                       foods.prefix(12).map(\.id))
    }

    func testNewestUnlabelledUseRemembersItsGrams() throws {
        let old = meal("old", time(daysAgo: 1, hour: 8), [.fixture(name: "Rice")])
        var latest = LedgerMealItem.fixture(name: "Rice", grams: 185)
        latest.servingLabel = nil
        let ranked = try library([meal("new", time(hour: 7), [latest]), old], now: time(hour: 8))
        let row = try XCTUnwrap(ranked.recents().first)
        XCTAssertEqual(row.lastServing, FoodServing(label: "100 g", quantity: 1.85, grams: 185))
        XCTAssertEqual(FoodSelection.remembered(row.lastServing, of: row.food).grams, 185)
    }

    func testMidnightWrapScores2345HalfAnHourFrom0015() throws {
        let snack = meal("snack", time(daysAgo: 1, hour: 23, minute: 45), [.fixture(name: "Rice")])
        let ranked = try library([snack], now: time(hour: 0, minute: 15))
        let expected = exp(-(0.5 / 24) / 21) * (0.25 + exp(-pow(0.5 / 1.5, 2)))
        XCTAssertEqual(try XCTUnwrap(ranked.recents().first).score, expected, accuracy: 1e-12)
    }

    func testSameLocalHourAcrossDaylightSavingChange() throws {
        // 08:00 in New York on both days, 25 elapsed hours.
        let formatter = ISO8601DateFormatter()
        let now = try XCTUnwrap(formatter.date(from: "2026-11-01T13:00:00Z"))
        let before = now.addingTimeInterval(-25 * 3_600)
        let ranked = FoodLibrary(bank: try testFoodBank(), meals: [meal("early", before, [.fixture(name: "Rice")])],
                                 now: now, timeZone: try XCTUnwrap(TimeZone(identifier: "America/New_York")))
        XCTAssertEqual(try XCTUnwrap(ranked.recents().first).score, 1.25 * exp(-25.0 / 24 / 21), accuracy: 1e-12)
    }

    func testBananaPlusTwoMoreGroupsBySortedFoodKeys() throws {
        let banana = LedgerMealItem.fixture(name: "Banana", foodId: "fdc:banana")
        let rice = LedgerMealItem.fixture(name: "Rice", grams: 101)
        var equivalentRice = rice
        equivalentRice.name = "White rice"
        equivalentRice.grams = 102
        let first = meal("first", time(daysAgo: 2, hour: 8), [banana, rice, .fixture(name: "Crème", foodId: nil)])
        var newest = meal("newest", time(daysAgo: 1, hour: 8), [.fixture(name: "creme", foodId: nil), equivalentRice, banana])
        newest.name = "Renamed breakfast"
        var different = first
        different.id = "other ingredients"
        different.items[1].foodId = "fdc:oil"
        var heavier = first
        heavier.id = "other grams"
        heavier.items[1].grams = 103
        XCTAssertEqual(first.name, "Banana + 2 more")
        XCTAssertEqual(first.name, different.name)
        let ranked = try library([first, different, newest, heavier], now: time(hour: 8))
        XCTAssertEqual(ranked.recentMeals.first?.id, newest.id)
        XCTAssertEqual(Set(ranked.recentMeals.map(\.id)), [newest.id, different.id])
    }

    func testAgainPreservesRepeatedFoodKeys() throws {
        let rice = LedgerMealItem.fixture(name: "Rice")
        let once = meal("once", time(daysAgo: 1, hour: 8), [rice])
        let twice = meal("twice", time(hour: 8), [rice, rice])
        XCTAssertEqual(try library([once, twice], now: time(hour: 8)).recentMeals.map(\.id), ["twice", "once"])
    }

    func testItemlessIdentityFoldsNameAndRoundsCalories() throws {
        var first = meal("first", time(daysAgo: 2, hour: 8), [])
        first.name = " Café "
        first.totals.calories = 199.7
        var same = meal("newest", time(daysAgo: 1, hour: 8), [])
        same.name = "CAFE"
        same.totals.calories = 200.4
        var other = same
        other.id = "different kcal"
        other.totals.calories = 200.5
        let ranked = try library([same, first, other], now: time(hour: 8))
        XCTAssertEqual(ranked.recentMeals.map(\.id), ["newest", "different kcal"])
        XCTAssertTrue(ranked.recents().isEmpty)
    }

    func testEditingOldMealCannotChangeShelvesRememberedPortionOrSearchBoost() throws {
        let now = time(hour: 8)
        let old = meal("old", time(daysAgo: 75, hour: 20), [.fixture(name: "Rice", grams: 300)])
        let later = meal("later", time(daysAgo: 10, hour: 20), [.fixture(name: "Rice", grams: 150)])
        let breakfast = meal("breakfast", time(daysAgo: 1, hour: 8), [.fixture(name: "Banana", foodId: "fdc:banana")])
        var edited = old
        edited.updatedAt = now
        let before = try library([old, later, breakfast], now: now)
        let after = try library([breakfast, later, edited], now: now)
        XCTAssertEqual(after.recents(), before.recents())
        XCTAssertEqual(after.recents().map(\.food.id), ["fdc:banana", "fdc:rice"])
        XCTAssertEqual(after.recentMeals.map(\.id), ["breakfast", "later"])
        XCTAssertEqual(after.recentMeals.map(\.id), before.recentMeals.map(\.id))
        XCTAssertEqual(after.history["fdc:rice"]?.lastUsed, later.createdAt)
        XCTAssertEqual(after.search("rice").first?.lastServing?.grams, 150)
        let withHistory = try XCTUnwrap(after.search("rice").first).score
        let withoutHistory = try XCTUnwrap(after.bank.search("rice", now: now).first).score
        let boost = 25 + 4 * log2(3.0) + 8 * exp(-now.timeIntervalSince(later.createdAt) / 86_400 / 14)
        XCTAssertEqual(withHistory - withoutHistory, boost, accuracy: 1e-10)
    }

    func testThreeYearDiaryBuildsHistoryAndBothShelvesWithinOneHundredMilliseconds() throws {
        let now = time(hour: 23)
        let nutrients = NutrientProfile(Dictionary(uniqueKeysWithValues: NutrientKey.allCases.enumerated().map {
            ($0.element, Double($0.offset + 1))
        }))
        let foods = (0..<64).map { index in
            Food(id: "food-\(index)", name: String(format: "Food %02d", index), aliases: [], category: "Test",
                 source: "test", nutrients: nutrients, portions: [.hundredGrams])
        }
        let bank = try FoodBank(foods: foods, dataVersion: "test")
        var meals: [LedgerMeal] = []
        for day in 0..<1_095 {
            for slot in 0..<4 {
                let id = day * 4 + slot
                let items = (0..<4).map { offset in
                    let food = foods[(id * 3 + offset) % foods.count]
                    let selection = FoodSelection(food: food, portion: .hundredGrams, quantity: Double(1 + id % 3))
                    var item = selection.ledgerItem(id: "\(id)-\(offset)")
                    if offset == 0 { item.foodId = nil }
                    return item
                }
                meals.append(meal("meal-\(id)", time(daysAgo: day, hour: 7 + slot * 4), items))
            }
        }
        XCTAssertEqual(meals.count * 4, 17_520)
        XCTAssertEqual(meals.last?.items.last?.nutrients?.values.count, 30)
        let start = ProcessInfo.processInfo.systemUptime
        let ranked = FoodLibrary(bank: bank, meals: meals, now: now, timeZone: utc)
        let often = ranked.recents()
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1_000
        print(String(format: "F-RANK: 4,380 meals, 17,520 items (4,380 without IDs), 30 nutrients, history + Often + Again %.3f ms", elapsed))
        XCTAssertEqual(ranked.history.entries.values.reduce(0) { $0 + $1.count }, 13_140)
        XCTAssertEqual(ranked.recentMeals.count, 8)
        XCTAssertEqual(often.count, 12)
        XCTAssertLessThanOrEqual(elapsed, 100)
    }
}
