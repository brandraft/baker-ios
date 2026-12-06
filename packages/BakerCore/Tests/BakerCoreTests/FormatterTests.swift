import XCTest
@testable import BakerCore

final class FormatterTests: XCTestCase {
    func testNumericUnitsKeepAmountBeforeUnit() {
        let formatter = NutritionFormatter()

        XCTAssertEqual(formatter.macro(35), "35\u{00A0}g")
        XCTAssertEqual(formatter.percent(72), "72%")
        XCTAssertEqual(formatter.calories(1234), "1,234")
    }

    func testMacroAmountKeepsOneDecimalUnderTenGrams() {
        let formatter = NutritionFormatter()
        XCTAssertEqual(formatter.macroAmount(6.64), "6.6")
        XCTAssertEqual(formatter.macroAmount(3), "3")
        XCTAssertEqual(formatter.macroAmount(9.96), "10")
        XCTAssertEqual(formatter.macroAmount(17.4), "17")
        XCTAssertEqual(formatter.macroAmount(1234), "1,234")
    }

    func testNutrientAmountRoundsForDisplayOnly() {
        let formatter = NutritionFormatter()
        XCTAssertEqual(formatter.nutrientAmount(28.56), "29")
        XCTAssertEqual(formatter.nutrientAmount(1820.4), "1,820")
        XCTAssertEqual(formatter.nutrientAmount(4.06), "4.1")
        XCTAssertEqual(formatter.nutrientAmount(2), "2")
        XCTAssertEqual(formatter.nutrientAmount(9.96), "10")
        XCTAssertEqual(formatter.nutrientAmount(0.04), "0.04")
        XCTAssertEqual(formatter.nutrientAmount(0.996), "1")
    }

    func testMealTimesUseOneTwentyFourHourClock() {
        let utc = TimeZone(identifier: "UTC")!
        let evening = ISO8601DateFormatter().date(from: "2026-10-14T20:00:00Z")!
        XCTAssertEqual(EntryTimestampFormatter.clockString(for: evening, timeZone: utc), "20:00")
        let now = ISO8601DateFormatter().date(from: "2026-12-04T09:00:00Z")!
        XCTAssertEqual(EntryTimestampFormatter.dayClockString(for: evening, now: now, timeZone: utc), "14 Oct · 20:00")
        let lastYear = ISO8601DateFormatter().date(from: "2025-10-14T07:05:00Z")!
        XCTAssertEqual(EntryTimestampFormatter.dayClockString(for: lastYear, now: now, timeZone: utc), "14 Oct 2025 · 7:05")
    }

    func testYearAndIntegerUseWesternDigits() {
        XCTAssertEqual(NutritionFormatter.shared.year(1992), "1992")
        XCTAssertEqual(NutritionFormatter.shared.integer(1234), "1,234")
        XCTAssertEqual(NutritionFormatter.shared.calories(-0.0), "0")
        XCTAssertEqual(NutritionFormatter.shared.number(-0.0), "0")
        XCTAssertEqual(NutritionFormatter.shared.number(-0.001), "0")
        XCTAssertEqual(NutritionFormatter.shared.number(-0.04), "-0.04")
    }

    // MARK: - Meal saved-time formatting (production review fix #13)

    private func fixedDate() -> Date {
        // 2026-06-27, 12:00 UTC.
        var components = DateComponents()
        components.year = 2026
        components.month = 6
        components.day = 27
        components.hour = 12
        components.minute = 0
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: components)!
    }

    func testEntryTimestampIsPlainEnglish() {
        let result = EntryTimestampFormatter.string(for: fixedDate(), timeZone: TimeZone(identifier: "UTC")!)

        XCTAssertTrue(result.contains("2026"), "expected Western year, got \(result)")
        XCTAssertTrue(result.contains("Jun"), "expected an English month, got \(result)")
        XCTAssertFalse(result.unicodeScalars.contains { (0x2066...0x2069).contains($0.value) }, "no bidi isolates")
    }
}
