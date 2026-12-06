import XCTest
@testable import BakerCore

/// P2: the Calendar is a page pushed over Today, and a day from it is a page pushed over the Calendar.
@MainActor
final class CalendarNavigationTests: XCTestCase {
    func testCalendarButtonPushesTheCalendarOverToday() {
        let router = BakerRouter()
        router.openCalendar()
        XCTAssertEqual(router.path, [.calendar])
        XCTAssertNil(router.sheet, "the Calendar is no longer a sheet")
        XCTAssertNil(router.cover)
        XCTAssertNil(router.selectedDay)
    }

    func testADayPushesOverTheCalendarAndBackPopsOneLevelAtATime() {
        let router = BakerRouter()
        router.openCalendar()
        router.openDay("2026-11-27", today: "2026-11-29")
        XCTAssertEqual(router.path, [.calendar, .day("2026-11-27")])
        XCTAssertEqual(router.selectedDay, "2026-11-27")
        router.path.removeLast()  // Back, by button or swipe
        XCTAssertEqual(router.path, [.calendar])
        XCTAssertNil(router.selectedDay, "back on the Calendar, logging goes to today again")
        router.path.removeLast()
        XCTAssertEqual(router.path, [])
    }

    func testTodaysRowGoesBackToToday() {
        let router = BakerRouter()
        router.openCalendar()
        router.openDay("2026-11-29", today: "2026-11-29")
        XCTAssertEqual(router.path, [])
    }

    func testOpeningADayReplacesAnyDayAlreadyAboveTheCalendar() {
        let router = BakerRouter(path: [.calendar, .day("2026-11-20"), .entryDetail(id: "meal")])
        router.openDay("2026-11-27", today: "2026-11-29")
        XCTAssertEqual(router.path, [.calendar, .day("2026-11-27")])
    }

    func testSelectedDayIsTheDeepestPushedDayEvenUnderAMeal() {
        XCTAssertEqual(BakerRoute.selectedDay(in: [.calendar, .day("2026-11-27"), .entryDetail(id: "m")]), "2026-11-27")
        XCTAssertNil(BakerRoute.selectedDay(in: [.entryDetail(id: "m")]))
        XCTAssertNil(BakerRoute.selectedDay(in: [.profile, .settings]))
    }

    func testCalendarOpensOverTodayFromAnyStack() {
        let router = BakerRouter(path: [.entryDetail(id: "m")])
        router.openCalendar()
        XCTAssertEqual(router.path, [.calendar])
    }

    func testBranchPaths() {
        XCTAssertEqual(AppBranch.today.path(), [])
        XCTAssertEqual(AppBranch.profile.path(), [.profile])
        XCTAssertEqual(AppBranch.calendar.path(), [.calendar])
        XCTAssertEqual(AppBranch.calendar.path(previousDay: "2026-11-27"), [.calendar, .day("2026-11-27")])
        XCTAssertEqual(AppBranch.today.path(previousDay: "2026-11-27"), [.calendar, .day("2026-11-27")])
    }

    func testCalendarDevRoutesOpenTheCalendarAndPastSampleOpensFridayOverIt() throws {
        for name in ["Calendar", "CalendarSample", "CalendarGaps", "History"] {
            let request = DevRouteRequest(screenName: name, appearance: .light, dataState: .populated)
            XCTAssertEqual(DevRouteParser.rootDestination(for: request), .app(AppRoute(branch: .calendar)), name)
        }
        let pastRequest = DevRouteRequest(screenName: "PastSample", appearance: .light, dataState: .populated)
        XCTAssertEqual(
            DevRouteParser.rootDestination(for: pastRequest),
            .app(AppRoute(branch: .calendar, path: [.calendar, .day("2026-11-27")]))
        )
    }

    func testClosingAMealPageKeepsThePastDayUnderIt() {
        let router = BakerRouter()
        router.replacePath(with: [.calendar, .day("2026-11-27"), .entryDetail(id: "m1")])
        router.closeEntryDetail()
        XCTAssertEqual(router.path, [.calendar, .day("2026-11-27")])
        XCTAssertEqual(router.selectedDay, "2026-11-27")
        // Nothing to close: a swipe-delete on the past day itself leaves the stack alone.
        router.closeEntryDetail()
        XCTAssertEqual(router.path, [.calendar, .day("2026-11-27")])
        router.replacePath(with: [.entryDetail(id: "m2")])
        router.closeEntryDetail()
        XCTAssertEqual(router.path, [])
    }

    func testMonthPagingStopsAtTodaysMonth() {
        XCTAssertEqual(CalendarPaging.month(containing: "2026-11-29"), "2026-11")
        XCTAssertEqual(CalendarPaging.adding(-1, to: "2026-11"), "2026-10")
        XCTAssertEqual(CalendarPaging.adding(-11, to: "2026-11"), "2025-12")
        XCTAssertEqual(CalendarPaging.adding(1, to: "2026-12"), "2027-01")
        XCTAssertFalse(CalendarPaging.canPageForward(from: "2026-11", today: "2026-11-29"))
        XCTAssertTrue(CalendarPaging.canPageForward(from: "2026-10", today: "2026-11-01"))
        XCTAssertTrue(CalendarPaging.canPageForward(from: "2025-12", today: "2026-01-01"))
    }
}
