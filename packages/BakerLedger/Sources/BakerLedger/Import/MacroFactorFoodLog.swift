import BakerNutrition
import Foundation

public struct MacroFactorFoodLogRow: Equatable, Sendable {
    public let line: Int
    /// Zero-padded Gregorian YYYY-MM-DD, as logged on the source device.
    public let day: String
    public let localMinute: Int?
    public let name: String
    public let servingLabel: String
    public let servingQuantity: Double?
    /// Mass of one serving. Nutrients are totals for the entire logged quantity.
    public let servingWeightGrams: Double?
    public let nutrients: NutrientProfile
    public let unsupportedColumns: [String]

    public var calories: Double? { nutrients[.energy] }
    public var fat: Double? { nutrients[.fat] }
    public var carbs: Double? { nutrients[.carbs] }
    public var protein: Double? { nutrients[.protein] }
}

public struct MacroFactorRowError: Error, Equatable, Sendable {
    public let line: Int
    public let reason: String
    var day: String? = nil
}

public struct MacroFactorParseResult: Sendable {
    public let unknownHeaders: [String]
    public let rows: [MacroFactorFoodLogRow]
    public let errors: [MacroFactorRowError]
    public let rowCountsByDay: [String: Int]
    /// Number of accepted rows reporting each unsupported source column, including explicit zero.
    public let unsupportedColumnCounts: [String: Int]
    public let dateRange: ClosedRange<String>?
}

public enum MacroFactorFoodLog {
    /// Invalid CSV syntax or headers fail the file. A malformed food record fails only its row.
    public static func parse(_ data: Data) throws -> MacroFactorParseResult {
        var reader = try CSVReader(data)
        let columns = try MacroFactorColumns(try reader.nextRecord()?.fields ?? [])
        var isoRows: [MacroFactorFoodLogRow] = []
        var slashRows: [MacroFactorFoodLogRow] = []
        var errors: [MacroFactorRowError] = []
        var rowCountsByDay: [String: Int] = [:]
        var allDatesUseSlashes = true
        while let record = try reader.nextRecord() {
            let day = record.fields.indices.contains(columns.day) ? MacroFactorDay(record.fields[columns.day]) : nil
            if let day { rowCountsByDay[day.iso, default: 0] += 1 }
            do {
                if day?.usesSlashes == false { allDatesUseSlashes = false }
                guard record.fields.count == columns.count else {
                    throw MacroFactorRowError(line: record.line, reason: "Expected \(columns.count) fields, found \(record.fields.count).")
                }
                guard let day else {
                    throw MacroFactorRowError(line: record.line, reason: "Invalid Date. Expected YYYY-MM-DD or consistent M/D/YYYY.")
                }
                let row = try parseRow(record, day: day.iso, columns: columns)
                if day.usesSlashes {
                    slashRows.append(row)
                } else {
                    isoRows.append(row)
                }
            } catch var error as MacroFactorRowError {
                error.day = day?.iso
                errors.append(error)
            }
        }

        let rows = allDatesUseSlashes ? slashRows : isoRows
        if !allDatesUseSlashes && !slashRows.isEmpty {
            for row in slashRows {
                errors.append(MacroFactorRowError(line: row.line, reason: "M/D/YYYY requires consistent dates throughout the file.", day: row.day))
            }
            errors.sort { $0.line < $1.line }
        }

        var counts: [String: Int] = [:]
        for row in rows {
            for header in row.unsupportedColumns { counts[header, default: 0] += 1 }
        }
        let days = rows.lazy.map(\.day)
        let range: ClosedRange<String>?
        if let first = days.min(), let last = days.max() {
            range = first...last
        } else {
            range = nil
        }
        return MacroFactorParseResult(unknownHeaders: columns.unknown, rows: rows, errors: errors, rowCountsByDay: rowCountsByDay,
                                     unsupportedColumnCounts: counts, dateRange: range)
    }

    private static func parseRow(_ record: CSVRecord, day: String, columns: MacroFactorColumns) throws -> MacroFactorFoodLogRow {
        let fields = record.fields
        let time = fields[columns.time]
        let minute = time.isEmpty ? nil : macroFactorMinute(time)
        if !time.isEmpty && minute == nil {
            throw MacroFactorRowError(line: record.line, reason: "Invalid Time. Expected h:mm AM/PM or HH:mm.")
        }
        let name = fields[columns.name]
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MacroFactorRowError(line: record.line, reason: "Missing Food Name.")
        }

        func number(at index: Int, header: String) throws -> Double? {
            let text = fields[index]
            guard !text.isEmpty else { return nil }
            guard let value = Double(text), value.isFinite, text.utf8.allSatisfy({
                (48...57).contains($0) || $0 == 46 || $0 == 43 || $0 == 45
            }) else {
                throw MacroFactorRowError(line: record.line, reason: "Invalid number in \(header). Expected a decimal point and no grouping separator.")
            }
            return value
        }

        var nutrients = NutrientProfile()
        var unsupported: [String] = []
        for column in columns.nutrients where !fields[column.index].isEmpty {
            let value = try number(at: column.index, header: column.header)
            if let value, value < 0 { throw MacroFactorRowError(line: record.line, reason: "Negative value in \(column.header).") }
            if let key = column.key {
                nutrients[key] = value
            } else {
                unsupported.append(column.header)
            }
        }
        return try MacroFactorFoodLogRow(
            line: record.line, day: day, localMinute: minute, name: name, servingLabel: fields[columns.label],
            servingQuantity: number(at: columns.quantity, header: "Serving Qty"),
            servingWeightGrams: number(at: columns.weight, header: "Serving Weight (g)"),
            nutrients: nutrients, unsupportedColumns: unsupported
        )
    }
}
