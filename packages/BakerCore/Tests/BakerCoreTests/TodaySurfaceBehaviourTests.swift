import Foundation
import XCTest
import BakerLedger
@testable import BakerCore

/// Today, a past day and the calendar (slice S3), over the prototype's sample.
final class TodaySurfaceBehaviourTests: XCTestCase {
    func testTransferDestinationsExcludeSourceAcrossMonthBoundary() {
        XCTAssertEqual(TodayTransferDates.recent(source: "2026-12-01", today: "2026-12-02"),
                       ["2026-12-02", "2026-11-30", "2026-11-29"])
        XCTAssertEqual(TodayTransferDates.recent(source: "2026-12-02", today: "2026-12-02"),
                       ["2026-12-01", "2026-11-30", "2026-11-29"])
    }

    func testCalendarIncludesNovemberInTheFirstDecemberWeek() throws {
        let weeks = YouHistory().diaryWeeks(month: "2026-12", today: "2026-12-03")
        let week = try XCTUnwrap(weeks.first)
        XCTAssertEqual(week.days.map(\.day), ["2026-12-03", "2026-12-02", "2026-12-01", "2026-11-30"])
        XCTAssertEqual(week.startDay, "2026-11-30")
        XCTAssertEqual(week.intake.loggedDays, 0)
    }

    private let l10n = BakerLocalization()

    private func snapshot(_ screen: String, _ state: DevRouteState = .populated, day: String? = nil) -> TodaySurfaceSnapshot {
        let seed = SwiftUIDevFixtures.seed(for: .init(screenName: screen, appearance: .light, dataState: state))
        return TodaySurfaceComposer.snapshot(seed: seed, selectedDateString: day, locallySavedMeals: [], deletedEntryIDs: [])
    }

    func testImportClearsDeletionAndPendingRestoreWithoutAnimatingScore() {
        var visibility = TodayMealVisibility()
        visibility.hide("first")
        visibility.hide("second")
        visibility.didRestore("second")
        visibility.reset()
        XCTAssertTrue(visibility.hidden.isEmpty)
        XCTAssertEqual(visibility.mutation, 2)
        visibility.publishedSeed()
        XCTAssertEqual(visibility.mutation, 2)
    }

    func testUndoRevealsMealAndAdvancesScoreTogetherWhenRefreshPublishes() {
        var state = TodayMealVisibility()
        state.hide("meal")
        XCTAssertFalse(state.isRestoring, "a delete's publish isn't animated as a whole")
        state.didRestore("meal")
        XCTAssertTrue(state.isRestoring, "the Undo's publish moves Training with the list")
        XCTAssertEqual(state.hidden, ["meal"])
        XCTAssertEqual(state.mutation, 1)
        state.publishedSeed()
        XCTAssertFalse(state.isRestoring)
        XCTAssertTrue(state.hidden.isEmpty)
        XCTAssertEqual(state.mutation, 2)
        state.publishedSeed()
        XCTAssertEqual(state.mutation, 2)
    }

    func testOutOfOrderMealsComposeOldestFirst() {
        var seed = SwiftUIDevFixtures.seed(for: .init(screenName: "TodaySample", appearance: .light, dataState: .populated))
        seed.todayMeals.reverse()
        let surface = TodaySurfaceComposer.snapshot(seed: seed, selectedDateString: nil, locallySavedMeals: [], deletedEntryIDs: [])
        XCTAssertGreaterThan(surface.meals.count, 1)
        XCTAssertEqual(surface.meals.map(\.createdAt), seed.todayMeals.map(\.createdAt).sorted())
    }

    // MARK: Left / over

    // MARK: Macro "left"

    func testMacroBarsShowGramsLeftAndFullGoalsOnAnEmptyDay() {
        func left(_ s: TodaySurfaceSnapshot) -> [Double] {
            [s.summary.protein, s.summary.carbs, s.summary.fat].map { $0.goal - $0.consumed }
        }
        XCTAssertEqual(left(snapshot("TodaySample")), [75, 79, 41], "the prototype's 75 g, 79 g, 41 g")
        XCTAssertEqual(left(snapshot("TodaySample", .empty)), [150, 220, 72])
        XCTAssertEqual(left(snapshot("TodayOver")), [37, -69, 1], "carbs read +69 g past the goal")
    }

    // MARK: Header

    func testTodayAndPastDayTitles() {
        let today = snapshot("TodaySample")
        XCTAssertTrue(today.isSelectedToday)
        XCTAssertTrue(today.header(todayTitle: "Today") == ("Today", "Sunday 29 November"))

        let friday = snapshot("PastSample", day: "2026-11-27")
        XCTAssertFalse(friday.isSelectedToday)
        XCTAssertTrue(friday.header(todayTitle: "Today") == ("Friday", "27 November"))
        XCTAssertEqual(friday.meals.map(\.name), ["Oats, berries", "Falafel bowl", "Flat white", "Sandwich, falafel"])
        XCTAssertEqual(friday.summary.consumedCalories, 1996)

        let first = snapshot("PastSample", day: "2026-11-01")
        XCTAssertTrue(first.header(todayTitle: "Today") == ("Sunday", "1 November"))
    }

    func testMealTimesUseTheTwentyFourHourClockWithoutALeadingZero() {
        XCTAssertEqual(EntryTimestampFormatter.clockString(for: "2026-11-29T07:40:00Z", timeZone: .gmt), "7:40")
        XCTAssertEqual(EntryTimestampFormatter.clockString(for: "2026-11-29T13:05:00.250Z", timeZone: .gmt), "13:05")
        XCTAssertNil(EntryTimestampFormatter.clockString(for: "not a time", timeZone: .gmt))
        let sample = snapshot("TodaySample").meals.map { EntryTimestampFormatter.clockString(for: $0.createdAt) }
        XCTAssertEqual(sample, ["7:40", "13:05", "16:20"], "fixtures land on the prototype's clock in any zone")
    }

    // MARK: Motion

    // MARK: Lift card

    func testLiftCardContinuesTodayAndOpensAFinishedSession() throws {
        let date = try XCTUnwrap(YouDates.date("2026-11-29")).addingTimeInterval(17 * 3600)
        let state = TrainingLogic.todayFixture(at: date)

        let active = TodayLiftCard(workout: try XCTUnwrap(state.active), now: date)
        XCTAssertEqual(active.name, "Upper A")
        XCTAssertEqual(active.minutes, 38)
        XCTAssertEqual(active.done, 9)
        XCTAssertEqual(active.sets, 16)
        XCTAssertEqual(active.pills, Array(repeating: true, count: 9) + Array(repeating: false, count: 7))
        XCTAssertFalse(active.isFinished)
        XCTAssertEqual(l10n.text("s3.lift", values: ["minutes": "38", "done": "9", "sets": "16"]), "38 min · 9/16")
        XCTAssertEqual(l10n.text(active.spokenKey, values: ["name": "Upper A", "done": "9", "sets": "16"]), "Upper A, 9 of 16 sets, continue")

        let friday = try XCTUnwrap(state.workouts.first { LedgerDay.string(for: $0.startedAt, timeZone: .gmt) == "2026-11-27" })
        let finished = TodayLiftCard(workout: friday, now: date)
        XCTAssertEqual(finished.name, "Lower B")
        XCTAssertEqual(finished.minutes, 52, "a finished workout keeps its own duration")
        XCTAssertEqual(finished.done, 18)
        XCTAssertEqual(finished.sets, 18)
        XCTAssertTrue(finished.isFinished)
        XCTAssertEqual(finished.workoutID, friday.id)
        XCTAssertEqual(l10n.text(finished.spokenKey, values: ["name": "Lower B", "done": "18", "sets": "18"]), "Lower B, 18 of 18 sets, finished")
    }

    // MARK: Calendar

    func testCalendarGroupsMondayWeeksNewestFirstWithAveragesAndTitles() {
        let seed = SwiftUIDevFixtures.seed(for: .init(screenName: "CalendarSample", appearance: .light, dataState: .populated))
        let weeks = YouDevFixtures.history(seed: seed, gaps: false).weeks(month: "2026-11", today: "2026-11-29", timeZone: .gmt)
        XCTAssertEqual(weeks.map(\.startDay), ["2026-11-23", "2026-11-16", "2026-11-09", "2026-11-02", "2026-11-01"])
        let this = weeks[0]
        XCTAssertEqual(this.days.map(\.day), (23...29).reversed().map { "2026-11-\($0)" })
        XCTAssertEqual(this.title(today: "2026-11-29", thisWeek: "This week"), "This week")
        XCTAssertEqual(weeks[1].title(today: "2026-11-29", thisWeek: "This week"), "16 – 22 Nov")
        XCTAssertEqual(weeks[4].title(today: "2026-11-29", thisWeek: "This week"), "26 Oct – 1 Nov", "a clipped week names its full range")
        XCTAssertEqual(weeks[4].monday, "2026-10-26")

        let totals = Dictionary(uniqueKeysWithValues: this.days.map { ($0.day, $0.total) })
        XCTAssertEqual(totals["2026-11-29"], 1172)
        XCTAssertEqual(totals["2026-11-27"], 1996)
        XCTAssertEqual(totals["2026-11-26"], 0)
        XCTAssertFalse(this.days.first { $0.day == "2026-11-26" }!.isLogged, "an empty day shows the empty strip and –")
        // Today and empty days stay out of the average.
        XCTAssertEqual(this.average!, Double(2095 + 1996 + 2000 + 2093 + 2260) / 5, accuracy: 0.001)
        let trained = this.days.filter { !$0.sessions.isEmpty }.map(\.day)
        XCTAssertEqual(trained, ["2026-11-29", "2026-11-27", "2026-11-25", "2026-11-23"])
    }
}
