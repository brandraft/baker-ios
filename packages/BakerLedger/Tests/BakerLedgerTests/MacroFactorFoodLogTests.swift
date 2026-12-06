import BakerNutrition
import Foundation
import XCTest
@testable import BakerLedger

final class MacroFactorFoodLogTests: XCTestCase {
    private func sample(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/MacroFactor"))
        return try Data(contentsOf: url)
    }

    private func headers() throws -> [String] {
        var reader = try CSVReader(sample("food-log.csv"))
        return try XCTUnwrap(reader.nextRecord()?.fields)
    }

    private func csvLine(_ cells: [String]) -> String {
        cells.map { field in
            if field.rangeOfCharacter(from: CharacterSet(charactersIn: ",\"\r\n")) != nil {
                return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return field
        }.joined(separator: ",")
    }

    /// Build records by source header so reordering headers also reorders the corresponding cells.
    private func log(_ records: [[String: String]], headers ordered: [String]? = nil) throws -> Data {
        let header = try ordered ?? headers()
        let base = ["Date": "2032-04-15", "Food Name": "Bread"]
        let lines = records.map { fields in csvLine(header.map { fields[$0] ?? base[$0] ?? "" }) }
        return Data(([csvLine(header)] + lines).joined(separator: "\n").utf8)
    }

    func testSyntheticFoodLogSample() throws {
        let result = try MacroFactorFoodLog.parse(sample("food-log.csv"))
        XCTAssertEqual(result.errors, [])
        XCTAssertEqual(result.unsupportedColumnCounts, [:])
        XCTAssertEqual(result.dateRange, "2032-04-15"..."2032-04-16")
        XCTAssertEqual(result.rows.map(\.line), [2, 3, 4, 5])
        XCTAssertEqual(result.rows.map(\.day), ["2032-04-15", "2032-04-15", "2032-04-15", "2032-04-16"])
        XCTAssertEqual(result.rows.map(\.localMinute), [495, 495, 725, 0])
        XCTAssertEqual(result.rows.map(\.name), ["Fixture rye, \"square\"", "Fixture rye, \"square\"", "Fixture lentil pot", "Fixture citrus cup"])
        XCTAssertEqual(result.rows.map(\.servingLabel), ["piece", "piece", "serving", "cup"])
        XCTAssertEqual(result.rows.map(\.servingQuantity), [2, 2, 1, 0.5])
        XCTAssertEqual(result.rows.map(\.servingWeightGrams), [25, 25, 150, nil])
        XCTAssertEqual(result.rows.map(\.calories), [100, 100, 160, 45])
        XCTAssertEqual(result.rows.map(\.fat), [2, 2, 4, 0])
        XCTAssertEqual(result.rows.map(\.carbs), [16, 16, 24, 11])
        XCTAssertEqual(result.rows.map(\.protein), [4, 4, 6, 0])
        XCTAssertEqual(result.rows.map { $0.nutrients[.fiber] }, [1.5, 1.5, 3.25, nil])
        XCTAssertEqual(result.rows.map { $0.nutrients[.caffeine] }, [0, 0, nil, nil])
        XCTAssertEqual(result.rows.map { $0.nutrients[.sodium] }, [nil, nil, 57.5, nil])
    }

    func testAllColumnsBySourcePositionAfterHeaderReordering() throws {
        let header = try headers()
        let fields = Dictionary(uniqueKeysWithValues: header.enumerated().dropFirst(4).map { ($0.element, String($0.offset)) })
        let result = try MacroFactorFoodLog.parse(log([fields, ["Folate (mcg)": "0"]], headers: header.reversed()))
        XCTAssertTrue(result.errors.isEmpty)
        let row = try XCTUnwrap(result.rows.first)
        XCTAssertEqual(row.servingQuantity, 4)
        XCTAssertEqual(row.servingWeightGrams, 5)
        let expected: [NutrientKey: Double] = [
            .energy: 6, .fat: 7, .carbs: 8, .protein: 9, .alcohol: 10, .vitaminB12: 11,
            .thiamin: 12, .riboflavin: 13, .niacin: 14, .vitaminB6: 16, .caffeine: 17, .calcium: 18,
            .cholesterol: 19, .saturatedFat: 25, .transFat: 26, .fiber: 27, .iron: 30, .magnesium: 34,
            .phosphorus: 43, .potassium: 44, .sodium: 46, .sugars: 48, .addedSugars: 49, .vitaminA: 54,
            .vitaminC: 55, .vitaminD: 56, .vitaminE: 57, .vitaminK: 58, .zinc: 60,
        ]
        XCTAssertEqual(row.nutrients.values, expected)
        let unsupported = header.indices.dropFirst(6).filter { !expected.values.contains(Double($0)) }.map { header[$0] }
        XCTAssertEqual(row.unsupportedColumns, Array(unsupported.reversed()))
        var counts = Dictionary(uniqueKeysWithValues: unsupported.map { ($0, 1) })
        counts["Folate (mcg)"] = 2
        XCTAssertEqual(result.unsupportedColumnCounts, counts)
        XCTAssertEqual(result.rows.last?.unsupportedColumns, ["Folate (mcg)"])
        XCTAssertTrue(try XCTUnwrap(result.rows.last).nutrients.isEmpty)
    }

    func testSummaryAndWorkbooksRefused() throws {
        let summary = try sample("summary-csv-derivative.csv")
        for unit in ["lbs", "lb", "kg"] {
            let text = String(decoding: summary, as: UTF8.self).replacingOccurrences(of: "(lbs)", with: "(\(unit))")
            XCTAssertThrowsError(try MacroFactorFoodLog.parse(Data(text.utf8))) { error in
                XCTAssertEqual(error as? MacroFactorHeaderError, .dailySummary)
                XCTAssertEqual(error.localizedDescription, "This is a daily summary, not the food log.")
            }
        }
        for file in ["food-log-sheet.xlsx", "granular.xlsx", "quick-compact.xlsx", "quick-with-log.xlsx"] {
            let data = try sample(file)
            XCTAssertThrowsError(try MacroFactorFoodLog.parse(data), file) { XCTAssertTrue($0 is CSVReadError) }
        }
    }

    func testExactHeaderSignatureAndWorkout() throws {
        let header = try headers()
        for missing in ["Time", "Calories (kcal)"] {
            let changed = header.filter { $0 != missing } + ["Unknown (g)", "Date"]
            XCTAssertThrowsError(try MacroFactorFoodLog.parse(Data(csvLine(changed).utf8))) {
                XCTAssertEqual($0 as? MacroFactorHeaderError, .invalidHeaders(missing: [missing], unknown: ["Unknown (g)"], duplicates: ["Date"]))
            }
        }
        let extended = Array(header.prefix(10)) + ["Notes"]
        let partial = try MacroFactorFoodLog.parse(log([["Notes": "free text"]], headers: extended))
        XCTAssertEqual(partial.unknownHeaders, ["Notes"])
        XCTAssertEqual(partial.rows.count, 1)
        let workout = ["Date", "Workout Duration", "Workout", "Exercise", "Exercise Base Weight (kg)", "Set Type", "Weight (kg)", "Reps", "RIR", "Duration", "Distance short (m)", "Distance long (km)"]
        XCTAssertThrowsError(try MacroFactorFoodLog.parse(Data(csvLine(workout).utf8))) {
            XCTAssertEqual($0 as? MacroFactorHeaderError, .invalidHeaders(
                missing: header.prefix(10).filter { $0 != "Date" }.sorted(), unknown: workout.dropFirst().sorted(), duplicates: []
            ))
        }
        let empty = try MacroFactorFoodLog.parse(log([]))
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertTrue(empty.errors.isEmpty)
        XCTAssertNil(empty.dateRange)
    }

    func testCivilDaysClockAndBlankMacros() throws {
        let times = ["", "12:00 AM", "12:00 PM", "1:59 PM", "00:00", "23:59"]
        let result = try MacroFactorFoodLog.parse(log(times.map { ["Time": $0, "Date": "2/29/2000"] }))
        XCTAssertTrue(result.errors.isEmpty)
        XCTAssertEqual(result.rows.map(\.localMinute), [nil, 0, 720, 839, 0, 1439])
        XCTAssertEqual(result.dateRange, "2000-02-29"..."2000-02-29")
        XCTAssertTrue(result.rows.allSatisfy { $0.servingQuantity == nil && $0.calories == nil && $0.fat == nil && $0.carbs == nil && $0.protein == nil })
        let badTimes = ["0:00 AM", "13:00 PM", "24:00", "00:60", "3:00", "04:5", "+1:05 PM"]
        let badDays = ["1900-02-29", "2032-04-31", "2032-4-15", "31/12/2032", "0000-01-01", ""]
        let invalid = try MacroFactorFoodLog.parse(log(badTimes.map { ["Time": $0] } + badDays.map { ["Date": $0] }))
        XCTAssertTrue(invalid.rows.isEmpty)
        XCTAssertEqual(invalid.errors.count, badTimes.count + badDays.count)
        XCTAssertNil(invalid.dateRange)
    }

    func testMixedDatesKeepOnlyISORowsInEitherOrder() throws {
        let dates = ["2032-12-31", "1/2/2032", "2032-01-01"]
        for order in [dates, Array(dates.reversed()), [dates[1], dates[0], dates[2]]] {
            let result = try MacroFactorFoodLog.parse(log(order.map { ["Date": $0] }))
            XCTAssertEqual(result.rows.map(\.day), order.filter { !$0.contains("/") })
            XCTAssertEqual(result.errors.map(\.line), [try XCTUnwrap(order.firstIndex(of: "1/2/2032")) + 2])
            XCTAssertEqual(result.dateRange, "2032-01-01"..."2032-12-31")
        }
    }

    func testRowErrorsUsePhysicalLinesAndExcludeInvalidNutrientCounts() throws {
        let fields = [
            ["Food Name": "Soup, \"rye\"\nsecond line", "Water (g)": "0.0"],
            ["Calories (kcal)": "12,5"], ["Serving Qty": "1,234"], ["Water (g)": "0,1"],
            ["Protein (g)": "nan"], ["Date": "2032-02-30"], ["Food Name": " "], ["Zinc (mg)": "2.25"],
        ]
        let data = try log(fields) + Data("\nshort,row\n".utf8)
        let result = try MacroFactorFoodLog.parse(data)
        XCTAssertEqual(result.rows.map(\.line), [2, 10])
        XCTAssertEqual(result.rows.first?.name, "Soup, \"rye\"\nsecond line")
        XCTAssertEqual(result.rows.last?.nutrients[.zinc], 2.25)
        XCTAssertEqual(result.unsupportedColumnCounts, ["Water (g)": 1])
        XCTAssertEqual(result.errors.map(\.line), [4, 5, 6, 7, 8, 9, 11])
        let reasons = ["Calories (kcal)", "Serving Qty", "Water (g)", "Protein (g)", "Date", "Food Name", "61 fields"]
        for (error, reason) in zip(result.errors, reasons) { XCTAssertTrue(error.reason.contains(reason), error.reason) }
        let decimalComma = try MacroFactorFoodLog.parse(log([["Carbs (g)": "2,5"]]))
        XCTAssertTrue(decimalComma.rows.isEmpty)
        XCTAssertEqual(decimalComma.errors.map(\.line), [2])
    }

    func testTenThousandFoodLogRowsUnderOneSecond() throws {
        let header = try headers()
        let fields = ["2032-04-15", "8:15 AM", "Rye, \"square\"", "piece"]
            + Array(repeating: "2.25", count: header.count - 4)
        let row = csvLine(fields) + "\r\n"
        let data = Data(("\u{FEFF}" + csvLine(header) + "\r\n" + String(repeating: row, count: 10_000)).utf8)
        let clock = ContinuousClock()
        let start = clock.now
        let result = try MacroFactorFoodLog.parse(data)
        let elapsed = start.duration(to: clock.now)
        print("Parsed \(result.rows.count) food log rows in \(elapsed).")
        XCTAssertEqual(result.rows.count, 10_000)
        XCTAssertTrue(result.errors.isEmpty)
        XCTAssertEqual(result.rows.last?.nutrients[.zinc], 2.25)
        XCTAssertEqual(result.unsupportedColumnCounts["Water (g)"], 10_000)
        #if !DEBUG
        XCTAssertLessThan(elapsed, .seconds(1))
        #endif
    }
}
