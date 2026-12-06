import Foundation
import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

final class YouHistoryTests: XCTestCase {
    func testLiveHistoryUsesRealLocalDateWhileFixturesKeepTheirClock() {
        let now = YouDates.date("2027-01-01")!.addingTimeInterval(3600)
        XCTAssertEqual(YouDates.today(now: now, timeZone: .gmt), "2027-01-01")
        XCTAssertEqual(YouDates.today(now: now, timeZone: TimeZone(secondsFromGMT: -5 * 3600)!), "2026-12-31")
        XCTAssertEqual(YouDates.today(fixtureDay: "2026-10-14", now: now), "2026-10-14")
    }

    func testLedgerWeeksAreNewestFirstAndExcludeTodayAndUnloggedDays() {
        let history = YouDevFixtures.october
        let weeks = history.weeks(month: "2026-10", today: "2026-10-14", timeZone: .gmt)
        XCTAssertEqual(weeks.map(\.startDay), ["2026-10-12", "2026-10-05", "2026-10-01"])
        XCTAssertEqual(weeks[0].days.map(\.day), ["2026-10-14", "2026-10-13", "2026-10-12"])
        XCTAssertEqual(weeks[0].average, 3640.0 / 2)
        XCTAssertEqual(weeks[1].average, 11080.0 / 6)
        XCTAssertEqual(weeks[2].average, 1850)
        XCTAssertEqual(history.day("2026-10-10").meals, [])
        XCTAssertEqual(history.day("2026-10-12", timeZone: .gmt).sessions, [YouTrainingSession(name: "Lower A", minutes: 50)])
        XCTAssertEqual(history.day("2026-10-14", timeZone: .gmt).sessions, [YouTrainingSession(name: "Upper A", minutes: nil)])
        XCTAssertEqual(history.trainingCount(month: "2026-10", timeZone: .gmt), 4)
        XCTAssertTrue(history.weeks(month: "2026-11", today: "2026-10-14").isEmpty)
    }
    func testCrossMonthIntakeIsIdenticalFromEitherMonth() throws {
        var history = YouDevFixtures.october
        var extra = try XCTUnwrap(history.meals.first)
        extra.day = "2026-09-28"
        extra.totals.calories = 500
        history.meals.append(extra)
        let sept = try XCTUnwrap(history.weeks(month: "2026-09", today: "2026-10-14").first)
        let oct = try XCTUnwrap(history.weeks(month: "2026-10", today: "2026-10-14").last)
        XCTAssertEqual(sept.intake, oct.intake)
        XCTAssertEqual(oct.intake.loggedDays, 3)
        XCTAssertEqual(oct.average, 1400)
        XCTAssertEqual(sept.days.first?.day, "2026-09-30")
        XCTAssertEqual(oct.days.last?.day, "2026-10-01")
    }

    func testWeekIntakeExcludesTodayFutureAndEmptyDays() throws {
        let history = YouDevFixtures.october
        let weeks = history.weeks(month: "2026-10", today: "2026-10-02")
        let week = try XCTUnwrap(weeks.first)
        XCTAssertEqual(week.intake.loggedDays, 1)
        XCTAssertEqual(week.average, 1770)
        let empty = try XCTUnwrap(history.weeks(month: "2026-10", today: "2026-10-01").first)
        XCTAssertEqual(empty.intake.loggedDays, 0)
        XCTAssertNil(empty.average)
    }

    func testSevenDaysRetainGapsAndUseOnlyCompletedLoggedDaysForAverage() {
        let days = YouDevFixtures.october.lastSevenDays(today: "2026-10-14")
        XCTAssertEqual(days.map(\.day), (8...14).map { String(format: "2026-10-%02d", $0) })
        XCTAssertEqual(days.map(\.total), [1570,2310,0,1810,1790,1850,1120])
        let summary = SevenDaySummary(days: days, today: "2026-10-14")
        XCTAssertEqual(summary.loggedDays, 5)
        XCTAssertEqual(summary.average, 1866)
        XCTAssertNil(SevenDaySummary(days: [], today: "2026-10-14").average)
    }
    func testChartCalendarSymbolsFollowLocale() {
        let german = Locale(identifier: "de_DE")
        XCTAssertEqual(YouFormat.monthName("2026-03-31", locale: german), "März")
        XCTAssertEqual(YouFormat.weekday("2026-03-31", locale: german), "Dienstag")
    }

    func testEveryDisplayedCalculationLineMatchesCalculatorAcrossAllChoicesAndClamp() {
        for gender in Gender.allCases {
            for activity in ActivityLevel.allCases {
                for goal in Goal.allCases {
                    for body in [(80.0,175.0,1995),(45.0,150.0,2006)] {
                        let input = CalorieInput(gender: gender, birthYear: body.2, heightCm: body.1, weightKg: body.0, activityLevel: activity, goal: goal)
                        let terms = NutritionGoalCalculator.terms(input: input, currentYear: 2026)
                        let lines = NutritionWorking.lines(input: input, currentYear: 2026)
                        XCTAssertEqual(lines[0].value, Int((10 * body.0 + 6.25 * body.1 - 5 * Double(2026 - body.2) + (gender == .male ? 5 : -161)).rounded()))
                        XCTAssertTrue(lines[0].expression.contains(gender == .male ? "+ 5" : "− 161"))
                        XCTAssertEqual(lines[1].value, NutritionGoalCalculator.maintenanceTDEE(input: input, currentYear: 2026))
                        XCTAssertTrue(lines[1].expression.contains(String(terms.activityMultiplier)))
                        XCTAssertEqual(lines[2].value, NutritionGoalCalculator.unclampedTarget(input: input, currentYear: 2026))
                        XCTAssertTrue(lines[2].expression.contains(String(abs(terms.adjustment))))
                        XCTAssertEqual(lines.last?.value, NutritionGoalCalculator.calculate(input: input, currentYear: 2026).calorieGoal)
                        XCTAssertEqual(lines.last?.kind == .floor, terms.isClamped)
                        if terms.isClamped { XCTAssertEqual(lines.last?.expression, "Raised to the 1,200 minimum") }
                        XCTAssertEqual(NutritionWorking.lines(input: input, currentYear: 2026, count: 1).count, 1)
                        XCTAssertEqual(NutritionWorking.lines(input: input, currentYear: 2026, count: 2).count, 2)
                    }
                }
            }
        }
    }
    func testProfileProofRoutesRetainTargetProvenanceAndEmptyWeightState() {
        for name in ["ProfileNoWeightTrend", "ProfileMathsWorking", "ProfileSuggestedNoWeight"] {
            let request = DevRouteRequest(screenName: name, appearance: .light)
            XCTAssertEqual(DevRouteParser.rootDestination(for: request), .app(AppRoute(branch: .profile)))
        }
        let noWeight = SwiftUIDevFixtures.seed(for: DevRouteRequest(screenName: "ProfileNoWeightTrend", appearance: .light))
        XCTAssertEqual(noWeight.profile.weightEntries, [])
        XCTAssertEqual(noWeight.profile.calorieTargetCustomised, true)
        let suggested = SwiftUIDevFixtures.seed(for: DevRouteRequest(screenName: "ProfileSuggested", appearance: .light))
        XCTAssertEqual(suggested.profile.calorieTargetCustomised, false)
        XCTAssertEqual(suggested.profile.calorieGoal, 2203)
    }

    func testWorkingWaitsForRealBodyAndBuildsWithSelections() {
        var draft = OnboardingDraft()
        XCTAssertTrue(NutritionWorking.lines(draft: draft, route: .body, currentYear: 2026).isEmpty)
        draft.gender = .male; draft.heightCm = 175; draft.weightKg = 80; draft.birthYear = 1995
        XCTAssertEqual(NutritionWorking.lines(draft: draft, route: .body, currentYear: 2026).map(\.kind), [.rest])
        XCTAssertEqual(NutritionWorking.lines(draft: draft, route: .activity, currentYear: 2026).map(\.kind), [.rest], "No activity is claimed before a choice")
        draft.activityLevel = .moderate
        XCTAssertEqual(NutritionWorking.lines(draft: draft, route: .activity, currentYear: 2026).map(\.kind), [.rest,.day])
        draft.goal = .lose
        XCTAssertEqual(NutritionWorking.lines(draft: draft, route: .goal, currentYear: 2026).map(\.kind), [.rest,.day,.goal])
        let goals = NutritionGoalCalculator.goals(calorieGoal: 1850)
        XCTAssertEqual(goals, CalorieGoals(calorieGoal: 1850, proteinGoal: 139, carbsGoal: 185, fatGoal: 62))
    }

    func testUncountedSpreadsPreferSmallestNamedHouseholdMeasureAndExplicitUnitsWin() throws {
        let bank = try BakerNutrition.FoodBank.loadBundled()
        let library = FoodLibrary(bank: bank)
        let draft = LocalMealReader.read("toast with butter", library: library)
        XCTAssertEqual(draft.selections.last?.portion.label, "1 pat")
        XCTAssertEqual(draft.selections.last?.grams, 7)
        XCTAssertEqual(LocalMealReader.read("toast with 1 tbsp butter", library: library).selections.last?.grams, 14)
        for text in ["honey", "jam", "olive oil", "peanut butter", "mayonnaise"] {
            let line = try XCTUnwrap(LocalMealReader.read(text, library: library).selections.first, text)
            let choices = line.food.portions.filter { $0.label.range(of: #"\b(pat|teaspoon|tsp|tablespoon|tbsp)\b"#, options: [.regularExpression,.caseInsensitive]) != nil }
            XCTAssertEqual(line.portion.grams, choices.map(\.grams).min(), text)
        }
    }
}
