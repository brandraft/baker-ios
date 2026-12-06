import XCTest

final class TodayAndCalendarUITests: BakerUITestCase {
    func testLiveQuickAddPersistsAcrossRelaunchAndPastDayLoggingUpdatesCalendar() throws {
        let (app, _) = launchLiveDiary(prefix: "live-today")
        // Skip onboarding on the fresh temporary diary.
        let begin = app.buttons["native-welcome-start"]
        XCTAssertTrue(begin.waitForExistence(timeout: 15))
        begin.tap()
        let skip = app.buttons["native-onboarding-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        let start = app.buttons["native-onboarding-ready-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()

        let add = app.buttons["native-today-add-button"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))

        func row(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'native-today-entry-' AND label BEGINSWITH %@", name)).firstMatch
        }

        let names = ["Oats", "Rice"]
        quickAdd(names[0], calories: "240", from: add, in: app)
        quickAdd(names[1], calories: "360", from: add, in: app)
        reveal(row(names[1]), in: app)
        XCTAssertLessThan(row(names[0]).frame.midY, row(names[1]).frame.midY, "oldest first")

        let hero = element(app, "native-today-logged-stage")
        for _ in 0..<6 where !app.buttons["native-today-date-picker"].isHittable { app.swipeDown() }
        let savedLabel = hero.label
        XCTAssertTrue(savedLabel.contains("600"), savedLabel)

        // Relaunch against the same temporary diary: totals persist.
        app.terminate()
        app.launch()
        XCTAssertTrue(hero.waitForExistence(timeout: 15))
        XCTAssertEqual(hero.label, savedLabel)

        // Log onto an empty past day and confirm Calendar reflects it, then delete.
        app.buttons["native-today-date-picker"].tap()
        let earlier = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'native-date-selector-day-' AND label CONTAINS[c] 'not logged'")).firstMatch
        if !earlier.waitForExistence(timeout: 3) { app.buttons["native-calendar-previous"].tap() }
        reveal(earlier, in: app)
        let earlierID = earlier.identifier
        earlier.tap()

        quickAdd("Soup", calories: "350", from: app.buttons["native-today-past-add"], in: app)
        XCTAssertTrue(row("Soup").waitForExistence(timeout: 5))
        tapBack(app)
        let dayRow = app.buttons[earlierID]
        reveal(dayRow, in: app)
        XCTAssertTrue(dayRow.label.contains("350 kcal"), dayRow.label)

        dayRow.tap()
        let soup = row("Soup")
        reveal(soup, in: app)
        soup.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(soup.waitForNonExistence(timeout: 5))
        tapBack(app)
        XCTAssertTrue(app.buttons[earlierID].label.lowercased().contains("not logged"))
    }

    func testNutrientsOpensFromTodayAndShowsPartialFiber() {
        let app = launch(screen: "NutrientsSample")
        let nutrients = app.buttons["native-today-nutrients-button"]
        XCTAssertTrue(nutrients.waitForExistence(timeout: 10))
        nutrients.tap()
        let fiber = element(app, "native-nutrient-fiber_g")
        XCTAssertTrue(fiber.waitForExistence(timeout: 5))
        XCTAssertEqual(fiber.label, "Fiber")
        XCTAssertEqual(fiber.value as? String, "0.04\u{00A0}g, known for 1 of 7 foods")
        app.buttons["native-nutrients-close"].tap()
        XCTAssertTrue(nutrients.waitForExistence(timeout: 5))
    }

    func testCalendarMonthNavigationCrossMonthHeaderAndPastDayNutrients() {
        let app = launch(screen: "CalendarGaps")
        let month = app.staticTexts["native-calendar-month"]
        XCTAssertTrue(month.waitForExistence(timeout: 10))
        XCTAssertEqual(month.label, "October 2026")
        app.buttons["native-calendar-previous"].tap()
        XCTAssertEqual(month.label, "September 2026")
        let header = app.staticTexts["native-calendar-average-2026-09-28"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertEqual(header.label, "Avg 1,850 kcal · Target 1,850 · 2 logged days")
        app.buttons["native-calendar-next"].tap()
        XCTAssertEqual(month.label, "October 2026")
        let day = app.buttons["native-date-selector-day-2026-10-13"]
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        day.tap()
        let nutrients = app.buttons["native-today-nutrients-button"]
        XCTAssertTrue(nutrients.waitForExistence(timeout: 5))
        nutrients.tap()
        let energy = element(app, "native-nutrient-energy_kcal")
        XCTAssertTrue(energy.waitForExistence(timeout: 5))
        XCTAssertEqual(energy.value as? String, "1,850\u{00A0}kcal")
    }

    func testCalendarAccessibilityControlsRemainReachable() {
        let app = launch(screen: "CalendarGaps", theme: "dark", largeText: true, extra: ["-reduceMotion"])
        XCTAssertTrue(app.buttons["native-calendar-previous"].waitForExistence(timeout: 10))
        app.buttons["native-calendar-previous"].tap()
        XCTAssertEqual(app.staticTexts["native-calendar-month"].label, "September 2026")
        app.buttons["native-calendar-next"].tap()
        let day = app.buttons["native-date-selector-day-2026-10-13"]
        reveal(day, in: app, swipes: 5)
        day.tap()
    }

    func testSwipeDeleteOnTodayHidesMealAndUndoRestoresIt() {
        let app = launch(screen: "TodaySample", longToasts: true)
        let row = app.buttons["native-today-entry-sample-0"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        let undo = app.buttons["native-today-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    func testCopyMealToYesterdayOpensDestinationFromToast() {
        let app = launch(screen: "TodaySample", longToasts: true)
        let row = app.buttons["native-today-entry-sample-0"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.press(forDuration: 1.0)
        let copy = app.buttons["Copy"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        let save = app.buttons["native-day-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        let go = app.buttons["native-go-to-day"]
        XCTAssertTrue(go.waitForExistence(timeout: 5))
        go.tap()
        XCTAssertTrue(element(app, "native-past-day").waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'native-today-entry-' AND identifier != 'native-today-entry-sample-28-0' AND label CONTAINS 'Oats, berries'")).firstMatch.waitForExistence(timeout: 5)
        )
    }
}
