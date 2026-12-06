import XCTest
@testable import BakerCore

final class MealReviewTests: XCTestCase {
    func testScanSaveRetainsFirstPayloadAfterUncertainFailure() {
        var state = ScanReviewSaveState<ReviewPortion>()
        XCTAssertFalse(state.isEditingLocked)
        XCTAssertEqual(state.begin(.half), .half)
        XCTAssertNil(state.begin(.double), "Repeated taps must not start another request")
        XCTAssertTrue(state.isLocked)
        state.finish(errorKey: "meals.saveFailed") // The diary may already have committed.
        XCTAssertFalse(state.didSave)
        XCTAssertFalse(state.isLocked, "The retry button must remain available")
        XCTAssertTrue(state.isEditingLocked, "Do not change a possibly committed request")
        XCTAssertEqual(state.errorKey, "meals.saveFailed")
        XCTAssertEqual(state.begin(.double), .half, "Even a changed binding must replay the original payload")
        XCTAssertNil(state.errorKey)
        state.finish(errorKey: nil)
        XCTAssertTrue(state.didSave)
        XCTAssertTrue(state.isLocked, "Stay locked during the success animation")
        XCTAssertNil(state.begin(.scanned))
    }

    func testManualRetryPreservesUUIDTimeAndNutritionUntilConfirmed() {
        let original = NewMeal(dailyLogId: "original-log", mealType: .snack, name: "Dates",
                               totals: NutritionTotals(calories: 66, protein: 0, carbs: 18, fat: 0),
                               portionDescription: "Two dates", source: .manual, id: "original-uuid",
                               createdAt: "2026-10-08T21:30:00Z")
        var state = ScanReviewSaveState<NewMeal>()
        XCTAssertEqual(state.begin(original), original)
        var edited = original
        edited.totals.calories = 100
        edited.createdAt = "2026-10-08T22:00:00Z"
        edited.dailyLogId = "different-log"
        for _ in 0..<2 {
            state.finish(errorKey: "meals.saveFailed")
            XCTAssertTrue(state.isEditingLocked)
            XCTAssertEqual(state.begin(edited), original)
        }
        state.finish(errorKey: nil)
        XCTAssertTrue(state.didSave)
        XCTAssertEqual(state.submittedPayload, original)
    }

    func testCurrentLocalTimeAndBackdatedLocalDay() throws {
        let riyadh = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let now = date("2026-10-08T21:30:00Z") // Oct 9, 00:30 locally
        XCTAssertEqual(MealEntryDate.initialDate(selectedDay: "2026-10-09", now: now, timeZone: riyadh), now)
        XCTAssertEqual(MealEntryDate.initialDate(selectedDay: "2026-10-07", now: now, timeZone: riyadh),
                       date("2026-10-06T21:30:00Z"))
        XCTAssertEqual(MealEntryDate.initialDate(selectedDay: "2026-10-08", isSelectedToday: true,
                                                 now: now, timeZone: riyadh), now)
    }

    func testEditingPreservesTimestampEvenIfDayDiffers() throws {
        let instant = "2026-10-08T21:30:00Z"
        XCTAssertEqual(MealEntryDate.initialDate(selectedDay: "2026-10-09", existingTimestamp: instant,
                                                now: date("2026-10-09T15:00:00Z")), date(instant))
        XCTAssertEqual(MealEntryDate.initialDate(selectedDay: "2026-10-09", existingTimestamp: "2026-10-08T21:30:00.000Z"), date(instant))
    }

    func testBackdatedTimeUsesTheSelectedDaysDSTOffset() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // July 12:00 local, backdate to January 12:00 local.
        XCTAssertEqual(MealEntryDate.initialDate(selectedDay: "2026-01-09", now: date("2026-07-09T16:00:00Z"), timeZone: zone),
                       date("2026-01-09T17:00:00Z"))
    }

    func testLedgerTimeUsesLocalZoneAndRejectsInvalidTimestamp() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let timestamp = "2026-10-08T21:30:00.000Z"
        let local = EntryTimestampFormatter.timeString(for: timestamp, timeZone: zone)
        let utc = EntryTimestampFormatter.timeString(for: timestamp, timeZone: .gmt)
        XCTAssertNotNil(local)
        XCTAssertNotEqual(local, utc)
        XCTAssertNil(EntryTimestampFormatter.timeString(for: "invalid"))
    }

    func testMealDetailsAndRowsShareLocalMidnight() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let instant = date("2026-10-08T21:30:00Z")
        let formatter = EntryTimestampFormatter.makeFormatter(timeZone: zone)
        let parts = formatter.calendar.dateComponents(in: zone, from: instant)
        XCTAssertEqual(parts.day, 9)
        XCTAssertEqual(parts.hour, 0)
        XCTAssertEqual(parts.minute, 30)
        let details = EntryTimestampFormatter.string(for: instant, timeZone: zone)
        XCTAssertEqual(details, formatter.string(from: instant))
        XCTAssertNotEqual(details, EntryTimestampFormatter.string(for: instant, timeZone: .gmt))
        formatter.dateStyle = .none
        XCTAssertEqual(EntryTimestampFormatter.timeString(for: "2026-10-08T21:30:00Z", timeZone: zone),
                       formatter.string(from: instant))
        XCTAssertEqual(EntryTimestampFormatter.makeFormatter().timeZone, .current)
    }

    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
}
