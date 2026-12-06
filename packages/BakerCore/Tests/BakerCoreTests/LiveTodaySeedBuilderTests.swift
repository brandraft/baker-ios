import XCTest
@testable import BakerCore

final class LiveTodaySeedBuilderTests: XCTestCase {
    private let profile = SwiftUIDevFixtures.profile(theme: .light)

    private func meal(id: String, logId: String, createdAt: String, calories: Double = 100) -> Meal {
        Meal(
            id: id,
            userId: profile.id,
            dailyLogId: logId,
            mealType: .lunch,
            name: "Meal",
            totals: NutritionTotals(calories: calories, protein: 1, carbs: 2, fat: 3),
            portionDescription: "portion",
            source: .ai,
            createdAt: createdAt
        )
    }

    private func log(id: String, date: String, calories: Double = 0, scanCount: Int = 0) -> DailyLog {
        DailyLog(
            id: id,
            userId: profile.id,
            date: date,
            totals: NutritionTotals(calories: calories, protein: 0, carbs: 0, fat: 0),
            scanCount: scanCount
        )
    }

    func testEmptyPayloadYieldsEmptyState() {
        let payload = LiveTodayPayload(
            profile: profile,
            todayLog: log(id: "today", date: "2026-06-27"),
            todayMeals: []
        )
        let seed = LiveTodaySeedBuilder.seed(
            from: payload
        )
        XCTAssertEqual(seed.state, .empty)
        XCTAssertTrue(seed.todayMeals.isEmpty)
        XCTAssertEqual(seed.weekLogs.first?.id, "today")
    }

    func testPopulatedPayloadYieldsPopulatedStateAndNewestFirst() {
        let payload = LiveTodayPayload(
            profile: profile,
            todayLog: log(id: "today", date: "2026-06-27", calories: 300, scanCount: 1),
            todayMeals: [
                meal(id: "a", logId: "today", createdAt: "2026-06-27T08:00:00Z"),
                meal(id: "b", logId: "today", createdAt: "2026-06-27T18:00:00Z"),
            ]
        )
        let seed = LiveTodaySeedBuilder.seed(
            from: payload
        )
        XCTAssertEqual(seed.state, .populated)
        XCTAssertEqual(seed.todayMeals.map(\.id), ["b", "a"])
    }

    func testTodayLogInjectedIntoRecentLogsWhenMissing() {
        let payload = LiveTodayPayload(
            profile: profile,
            todayLog: log(id: "today", date: "2026-06-27"),
            todayMeals: [],
            recentLogs: [log(id: "yesterday", date: "2026-06-26", calories: 500)]
        )
        let seed = LiveTodaySeedBuilder.seed(
            from: payload
        )
        XCTAssertEqual(seed.weekLogs.first?.id, "today")
        XCTAssertTrue(seed.weekLogs.contains { $0.id == "yesterday" })
    }

    func testTodayLogNotDuplicatedWhenAlreadyInRecentLogs() {
        let today = log(id: "today", date: "2026-06-27", calories: 100, scanCount: 1)
        let payload = LiveTodayPayload(
            profile: profile,
            todayLog: today,
            todayMeals: [meal(id: "a", logId: "today", createdAt: "2026-06-27T08:00:00Z")],
            recentLogs: [today, log(id: "yesterday", date: "2026-06-26")]
        )
        let seed = LiveTodaySeedBuilder.seed(
            from: payload
        )
        XCTAssertEqual(seed.weekLogs.filter { $0.id == "today" }.count, 1)
    }

    func testLoadingAndErrorPassThrough() {
        let payload = LiveTodayPayload(
            profile: profile,
            todayLog: log(id: "today", date: "2026-06-27"),
            todayMeals: []
        )
        let seed = LiveTodaySeedBuilder.seed(
            from: payload,
            isLoading: true,
            errorMessage: "boom"
        )
        XCTAssertTrue(seed.isLoading)
        XCTAssertEqual(seed.todayErrorMessage, "boom")
    }

    func testComposerRendersLiveSeedIdenticallyToFixtureShape() {
        // A live payload flows through the same composer the mock path uses.
        let payload = LiveTodayPayload(
            profile: profile,
            todayLog: log(id: "today", date: "2026-06-27", calories: 250, scanCount: 1),
            todayMeals: [meal(id: "a", logId: "today", createdAt: "2026-06-27T08:00:00Z", calories: 250)]
        )
        let seed = LiveTodaySeedBuilder.seed(
            from: payload
        )
        let snapshot = TodaySurfaceComposer.snapshot(
            seed: seed,
            selectedDateString: nil,
            locallySavedMeals: [],
            deletedEntryIDs: []
        )
        XCTAssertEqual(snapshot.meals.map(\.id), ["a"])
        XCTAssertEqual(snapshot.summary.consumedCalories, 250)
        XCTAssertTrue(snapshot.isSelectedToday)
    }

    func testLoadingSeedStartsLoadingWithoutDevFixtures() {
        let liveSeed = LiveTodaySeedBuilder.loadingSeed(profile: profile, date: Date(timeIntervalSince1970: 1_782_561_600))
        XCTAssertTrue(liveSeed.isLoading)
        XCTAssertTrue(liveSeed.todayMeals.isEmpty)
        XCTAssertEqual(liveSeed.profile.id, profile.id)
        XCTAssertEqual(liveSeed.state, .empty)

        let devFallback = LiveTodaySeedBuilder.loadingSeed(profile: nil, date: Date(timeIntervalSince1970: 1_782_561_600), isLoading: false)
        XCTAssertFalse(devFallback.isLoading)
        XCTAssertTrue(devFallback.todayMeals.isEmpty)
    }
}
