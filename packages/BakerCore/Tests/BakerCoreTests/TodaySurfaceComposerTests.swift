import XCTest
@testable import BakerCore

final class TodaySurfaceComposerTests: XCTestCase {
    private func request(state: DevRouteState) -> DevRouteRequest {
        DevRouteRequest(screenName: "Dashboard", appearance: .light, dataState: state)
    }

    private func meal(
        id: String,
        logId: String,
        calories: Double,
        source: MealSource = .manual,
        createdAt: String = "2026-06-27T12:00:00Z"
    ) -> Meal {
        Meal(
            id: id,
            userId: "mock-user",
            dailyLogId: logId,
            mealType: .snack,
            name: "Meal",
            totals: NutritionTotals(calories: calories, protein: 1, carbs: 2, fat: 3),
            portionDescription: "portion",
            source: source,
            createdAt: createdAt
        )
    }

    // MARK: Snapshot — mock parity

    func testEmptySeedProducesEmptySnapshot() {
        let seed = SwiftUIDevFixtures.seed(for: request(state: .empty))
        let snapshot = TodaySurfaceComposer.snapshot(
            seed: seed,
            selectedDateString: nil,
            locallySavedMeals: [],
            deletedEntryIDs: []
        )
        XCTAssertEqual(snapshot.dateString, seed.todayLog.date)
        XCTAssertTrue(snapshot.isSelectedToday)
        XCTAssertTrue(snapshot.meals.isEmpty)
        XCTAssertEqual(snapshot.summary.consumedCalories, 0)
    }

    func testPopulatedSeedProducesFixtureMeals() {
        let seed = SwiftUIDevFixtures.seed(for: request(state: .populated))
        let snapshot = TodaySurfaceComposer.snapshot(
            seed: seed,
            selectedDateString: nil,
            locallySavedMeals: [],
            deletedEntryIDs: []
        )
        XCTAssertEqual(snapshot.meals.map(\.id), seed.todayMeals.map(\.id))
        XCTAssertEqual(snapshot.summary.mealCount, seed.todayMeals.count)
    }

    // MARK: Runtime overlays

    func testLocallySavedMealAppearsFirstAndUpdatesTotals() {
        let seed = SwiftUIDevFixtures.seed(for: request(state: .empty))
        let saved = meal(id: "local-1", logId: seed.todayLog.id, calories: 500)
        let snapshot = TodaySurfaceComposer.snapshot(
            seed: seed,
            selectedDateString: seed.todayLog.date,
            locallySavedMeals: [saved],
            deletedEntryIDs: []
        )
        XCTAssertEqual(snapshot.meals.first?.id, "local-1")
        XCTAssertEqual(snapshot.summary.consumedCalories, 500)
    }

    func testSavedMealWinsOverFixtureWithSameId() {
        let seed = SwiftUIDevFixtures.seed(for: request(state: .populated))
        guard let fixtureId = seed.todayMeals.first?.id else {
            return XCTFail("expected a fixture meal")
        }
        let override = meal(id: fixtureId, logId: seed.todayLog.id, calories: 999)
        let snapshot = TodaySurfaceComposer.snapshot(
            seed: seed,
            selectedDateString: seed.todayLog.date,
            locallySavedMeals: [override],
            deletedEntryIDs: []
        )
        let matches = snapshot.meals.filter { $0.id == fixtureId }
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.totals.calories, 999)
    }

    func testMovedOverlayLeavesSourceAndAppearsAtDestination() throws {
        let seed = SwiftUIDevFixtures.seed(for: request(state: .populated))
        var moved = try XCTUnwrap(seed.todayMeals.first)
        let yesterday = try XCTUnwrap(seed.weekLogs.first { $0.date < seed.todayLog.date })
        moved.dailyLogId = yesterday.id
        let source = TodaySurfaceComposer.snapshot(seed: seed, selectedDateString: seed.todayLog.date,
                                                  locallySavedMeals: [moved], deletedEntryIDs: [])
        let destination = TodaySurfaceComposer.snapshot(seed: seed, selectedDateString: yesterday.date,
                                                       locallySavedMeals: [moved], deletedEntryIDs: [])
        XCTAssertFalse(source.meals.contains { $0.id == moved.id })
        XCTAssertEqual(source.summary.consumedCalories, source.meals.reduce(0) { $0 + $1.totals.calories })
        XCTAssertTrue(destination.meals.contains(moved))
    }

    func testDeletedEntryIsRemovedFromMealsAndTotals() {
        let seed = SwiftUIDevFixtures.seed(for: request(state: .populated))
        guard let deletedId = seed.todayMeals.first?.id else {
            return XCTFail("expected a fixture meal")
        }
        let snapshot = TodaySurfaceComposer.snapshot(
            seed: seed,
            selectedDateString: seed.todayLog.date,
            locallySavedMeals: [],
            deletedEntryIDs: [deletedId]
        )
        XCTAssertFalse(snapshot.meals.contains { $0.id == deletedId })
    }

    // MARK: Selected-day resolution

    func testSelectedPreviousDayDefaultsToPreviousLog() {
        let seed = SwiftUIDevFixtures.seed(for: request(state: .selectedPreviousDay))
        let expected = TodaySurfaceComposer.defaultSelectedDateString(for: seed)
        XCTAssertNotEqual(expected, seed.todayLog.date)
        let snapshot = TodaySurfaceComposer.snapshot(
            seed: seed,
            selectedDateString: nil,
            locallySavedMeals: [],
            deletedEntryIDs: []
        )
        XCTAssertEqual(snapshot.dateString, expected)
        XCTAssertFalse(snapshot.isSelectedToday)
    }

    func testUnknownDateFallsBackToEmptyLog() {
        let seed = SwiftUIDevFixtures.seed(for: request(state: .populated))
        let snapshot = TodaySurfaceComposer.snapshot(
            seed: seed,
            selectedDateString: "1999-01-01",
            locallySavedMeals: [],
            deletedEntryIDs: []
        )
        XCTAssertEqual(snapshot.log.id, "empty-1999-01-01")
        XCTAssertTrue(snapshot.meals.isEmpty)
    }

    // MARK: Log arithmetic

    func testDailyLogReflectingRecomputesTotals() {
        let base = DailyLog(
            id: "log",
            userId: "u",
            date: "2026-06-27",
            totals: NutritionTotals(calories: 9999, protein: 9, carbs: 9, fat: 9),
            scanCount: 5
        )
        let meals = [
            meal(id: "a", logId: "log", calories: 100, source: .ai),
            meal(id: "b", logId: "log", calories: 200, source: .manual),
        ]
        let reflected = TodaySurfaceComposer.dailyLog(base, reflecting: meals)
        XCTAssertEqual(reflected.totals.calories, 300)
        XCTAssertEqual(reflected.scanCount, 1)
    }

    func testDailyLogAddingFoldsOntoExistingTotals() {
        let base = DailyLog(
            id: "log",
            userId: "u",
            date: "2026-06-27",
            totals: NutritionTotals(calories: 100, protein: 0, carbs: 0, fat: 0),
            scanCount: 1
        )
        let added = TodaySurfaceComposer.dailyLog(base, adding: [meal(id: "a", logId: "log", calories: 50, source: .ai)])
        XCTAssertEqual(added.totals.calories, 150)
        XCTAssertEqual(added.scanCount, 2)
    }

    // MARK: Entry lookup

    func testMealForEntryDetailFindsFixtureAndSaved() {
        let seed = SwiftUIDevFixtures.seed(for: request(state: .populated))
        let fixtureId = seed.todayMeals.first?.id ?? ""
        XCTAssertNotNil(TodaySurfaceComposer.mealForEntryDetail(
            fixtureId,
            seed: seed,
            locallySavedMeals: [],
            deletedEntryIDs: []
        ))

        let saved = meal(id: "local-3", logId: seed.todayLog.id, calories: 10)
        XCTAssertEqual(
            TodaySurfaceComposer.mealForEntryDetail(
                "local-3",
                seed: seed,
                locallySavedMeals: [saved],
                deletedEntryIDs: []
            )?.id,
            "local-3"
        )
    }

    // MARK: Date arithmetic

    func testDateArithmeticValidatesDayStrings() {
        XCTAssertTrue(TodayDateArithmetic.isValidDayString("2026-06-27"))
        XCTAssertFalse(TodayDateArithmetic.isValidDayString("not-a-date"))
        XCTAssertFalse(TodayDateArithmetic.isValidDayString(""))
    }
}
