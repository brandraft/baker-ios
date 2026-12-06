import Foundation
import BakerNutrition

/// What a nutrition panel says, as read from OCR lines: values in the panel's own basis (per
/// serving for a US Nutrition Facts panel, per 100 g or 100 ml for an EU/UK table). Nothing
/// here is saved; it prefills a form the user confirms.
public struct NutritionLabelReading: Equatable, Sendable {
    public enum Basis: String, Equatable, Sendable {
        case perServing
        case per100
    }

    public var basis: Basis
    /// The serving weight in grams (millilitres for liquids), when the label states one.
    public var servingGrams: Double?
    /// The serving as printed, e.g. `1 cup (228g)`.
    public var servingText: String?
    /// The table is per 100 ml or the serving is in millilitres.
    public var isLiquid: Bool
    /// Amounts in the basis, in each key's unit.
    public var values: [NutrientKey: Double]

    public init(basis: Basis, servingGrams: Double? = nil, servingText: String? = nil, isLiquid: Bool = false,
                values: [NutrientKey: Double] = [:]) {
        self.basis = basis
        self.servingGrams = servingGrams
        self.servingText = servingText
        self.isLiquid = isLiquid
        self.values = values
    }

    public var isEmpty: Bool { values.isEmpty }
}

/// Reads US Nutrition Facts and EU/UK nutrition tables from OCR lines. Deterministic and
/// forgiving of OCR noise (`Og` for `0g`, decimal commas, values on the next line); anything
/// it cannot read is left empty for the user.
public enum NutritionLabelParser {
    public static func highlightKey(_ text: String) -> NutrientKey? {
        let line = normalize(text)
        if isEnergy(line) { return .energy }
        guard let (key, _) = nutrient(in: line) else { return nil }
        switch key.nutrient {
        case .protein, .carbs, .fat: return key.nutrient
        default: return nil
        }
    }

    public static func parse(_ rawLines: [String]) -> NutritionLabelReading {
        let lines = joinedLabels(rawLines.map(normalize)).flatMap(splitSideBySide).filter { !$0.isEmpty }
        let header = basisHeader(in: lines)
        var reading = NutritionLabelReading(basis: header.basis, isLiquid: header.isLiquid)
        let column = header.column

        if let serving = servingSize(in: lines) ?? header.serving {
            reading.servingText = serving.text
            reading.servingGrams = serving.grams
            if serving.isMillilitres { reading.isLiquid = true }
        }

        var index = 0
        while index < lines.count {
            let line = lines[index]
            let next = index + 1 < lines.count ? lines[index + 1] : nil
            defer { index += 1 }

            if line.contains("added sugar") {
                if reading.values[.addedSugars] == nil, let amount = selected(amounts(in: line), column: column) {
                    reading.values[.addedSugars] = amount.value(in: .addedSugars)
                }
                continue
            }
            if isEnergy(line) {
                if reading.values[.energy] == nil, let kcal = energy(line: line, next: next, column: column) {
                    reading.values[.energy] = kcal
                }
                continue
            }
            guard let (key, rest) = nutrient(in: line) else { continue }
            var found = amounts(in: rest)
            if found.isEmpty, let next, isValueOnly(next) { found = amounts(in: next) }
            guard !found.isEmpty else { continue }
            guard let amount = selected(found, column: column) else { continue }
            if key == .salt {
                if reading.values[.sodium] == nil { reading.values[.sodium] = amount.value(in: .salt) * 400 }
            } else if reading.values[key.nutrient] == nil || key == .sodium {
                reading.values[key.nutrient] = amount.value(in: key)
            }
        }
        return reading
    }

    // MARK: Lines

    /// Lowercased, OCR slips fixed: `O`/`o` read for zero before a unit, decimal commas, `µg`.
    static func normalize(_ line: String) -> String {
        var text = line.lowercased()
            .replacingOccurrences(of: "µg", with: "mcg")
            .replacingOccurrences(of: "μg", with: "mcg")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
        text = replace(#"(?<=\d),(?=\d)"#, in: text, with: ".")
        text = replace(#"(?<![a-z])o(?=\s?(?:g|mg|mcg|kcal|kj)\b)"#, in: text, with: "0")
        text = replace(#"(?<=\d)o(?=\s?(?:g|mg|mcg)\b)"#, in: text, with: "0")
        text = replace(#"\s+"#, in: text, with: " ")
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }

    /// Compact panels place several nutrients on one line. Split only after an amount,
    /// preserving multi-word labels, energy pairs and the columns belonging to each nutrient.
    static func splitSideBySide(_ line: String) -> [String] {
        let labels = #"(?:total\s+)?(?:fat|carbohydrates?|carbs?|sugars?|proteins?|sodium|salt|cholesterol|dietary\s+fi(?:ber|bre)|fi(?:ber|bre)|saturated\s+fat|trans\s?fat|vitamin\s+d|vit\.\s?d|calcium|iron|potassium|energy|calories|includes|of\s+which)\b"#
        let marked = replace(#"(?:(?<=[0-9%g])|(?<=kcal)|(?<=kj)|(?<=iu))(?:\s*[•·;|]\s*|\s+)(?=("# + labels + #"))"#, in: line, with: "\n")
        let parts = marked.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count > 1, parts.dropLast().allSatisfy({ $0.contains(where: \.isNumber) }) else { return [line] }
        return parts
    }

    /// OCR sometimes puts a label prefix on its own line; never join unrelated nutrient rows.
    static func joinedLabels(_ lines: [String]) -> [String] {
        var result: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if ["total", "dietary", "of which", "saturated", "trans"].contains(line), index + 1 < lines.count {
                result.append(line + " " + lines[index + 1])
                index += 2
            } else {
                result.append(line)
                index += 1
            }
        }
        return result
    }

    /// Never silently substitute another column when the selected value is missing.
    static func selected(_ amounts: [Amount], column: Int) -> Amount? {
        amounts.indices.contains(column) ? amounts[column] : nil
    }

    /// A line holding only numbers and units (a value OCR split from its label).
    static func isValueOnly(_ line: String) -> Bool {
        let letters = replace(#"(\d)\s?(kcal|kj|mcg|mg|ml|g|iu)(?![a-z])"#, in: line, with: "$1").filter(\.isLetter)
        return letters.isEmpty && line.contains(where: \.isNumber)
    }

    // MARK: Basis

    struct Header {
        var basis: NutritionLabelReading.Basis
        var isLiquid: Bool
        /// Which value column holds the basis (0 = first).
        var column: Int
        var serving: Serving?
    }

    /// EU/UK tables state "per 100 g" (or 100 ml) in a header; US panels say "serving size" and
    /// "amount per serving". The 100 g column is usually first; when a serving column comes
    /// first, values are read from the second.
    static func basisHeader(in lines: [String]) -> Header {
        let per100 = #"(per|pour|/)?\s*100\s?(g|ml)\b"#
        let headings = lines.filter { nutrient(in: $0) == nil && !isEnergy($0)
            && !$0.contains("serving size") && !$0.contains("daily value") && !$0.contains("calorie diet") }
        guard let headerLine = headings.first(where: { $0.range(of: per100, options: .regularExpression) != nil
                && !$0.contains("calories") }) else {
            let servingHeadings = headings.filter { $0.hasPrefix("per ") || $0.hasPrefix("amount per ") }.joined(separator: " ")
            let servingColumn = servingHeadings.range(of: #"per (container|package).*per serving"#, options: .regularExpression) != nil ? 1 : 0
            return Header(basis: .perServing, isLiquid: false, column: servingColumn)
        }
        let headerIndex = headings.firstIndex(of: headerLine)!
        var line = headerLine
        if headerIndex > 0, headings[headerIndex - 1].range(of: #"^per (serving|portion|glass|\d)"#, options: .regularExpression) != nil {
            line = headings[headerIndex - 1] + " " + line
        }
        if headerIndex + 1 < headings.count, headings[headerIndex + 1].range(of: #"^per (serving|portion|glass|\d)"#, options: .regularExpression) != nil {
            line += " " + headings[headerIndex + 1]
        }
        let match = line.range(of: per100, options: .regularExpression)!
        let isLiquid = line[match].contains("ml")
        // Anything naming a serving before the 100 g heading means the serving column is first.
        let before = String(line[..<match.lowerBound])
        let column = before.range(of: #"(per|serving|portion|\d\s?(g|ml)\b)"#, options: .regularExpression) == nil ? 0 : 1
        // A serving column in the header ("per 30g serving", "portion (30 g)").
        var serving: Serving?
        let afterHundred = String(line[match.upperBound...]) + " " + String(line[..<match.lowerBound])
        if let grams = firstMatch(#"(\d+(?:\.\d+)?)\s?(g|ml)\b"#, in: afterHundred),
           afterHundred.range(of: #"serving|portion|per"#, options: .regularExpression) != nil {
            serving = Serving(text: "\(grams.0) \(grams.1)", grams: grams.number, isMillilitres: grams.1 == "ml")
        }
        return Header(basis: .per100, isLiquid: isLiquid, column: column, serving: serving)
    }

    // MARK: Serving

    struct Serving {
        var text: String
        var grams: Double?
        var isMillilitres: Bool
    }

    /// "Serving size 1 cup (228g)", the weight possibly on the next line.
    static func servingSize(in lines: [String]) -> Serving? {
        guard let index = lines.firstIndex(where: { $0.contains("serving size") || $0.hasPrefix("serving ") }) else { return nil }
        let line = lines[index]
        let start = line.range(of: "serving size")?.upperBound ?? line.range(of: "serving")!.upperBound
        var text = String(line[start...]).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        let next = index + 1 < lines.count ? lines[index + 1] : nil
        if text.isEmpty, let next, nutrient(in: next) == nil, !isEnergy(next) {
            text = next
        }
        var weight = firstMatch(#"(\d+(?:\.\d+)?)\s?(g|ml)\b"#, in: text)
        if weight == nil, let next, next != text, isValueOnly(next) || next.hasPrefix("("),
           let found = firstMatch(#"(\d+(?:\.\d+)?)\s?(g|ml)\b"#, in: next) {
            weight = found
            text += " (\(found.0)\(found.1))"
        }
        guard !text.isEmpty || weight != nil else { return nil }
        return Serving(text: text, grams: weight?.number, isMillilitres: weight?.1 == "ml")
    }

    private static func firstMatch(_ pattern: String, in text: String) -> (String, String, number: Double)? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let numberRange = Range(match.range(at: 1), in: text), let unitRange = Range(match.range(at: 2), in: text),
              let number = Double(text[numberRange]) else { return nil }
        return (String(text[numberRange]), String(text[unitRange]), number)
    }

    // MARK: Energy

    static func isEnergy(_ line: String) -> Bool {
        (line.hasPrefix("energy") || line.hasPrefix("calories") || line.hasPrefix("energie"))
            && !line.contains("calories from") && !line.contains("calorie diet")
    }

    /// kcal from the basis column; kJ ÷ 4.184 when only kJ is printed. A US "Calories" value
    /// has no unit. Values OCR placed on the next line are used when this line has none.
    static func energy(line: String, next: String?, column: Int) -> Double? {
        var tokens = amounts(in: line)
        if let next, isValueOnly(next), !tokens.contains(where: { $0.unit == "kcal" }) {
            tokens += amounts(in: next)
        }
        let kcal = tokens.filter { $0.unit == "kcal" }
        if !kcal.isEmpty { return selected(kcal, column: column)?.number }
        let kilojoules = tokens.filter { $0.unit == "kj" }
        if !kilojoules.isEmpty { return selected(kilojoules, column: column).map { $0.number / 4.184 } }
        let plain = tokens.filter { $0.unit == nil }.map(\.number)
        guard !plain.isEmpty else { return nil }
        if line.hasPrefix("calories") { return plain.indices.contains(column) ? plain[column] : nil }
        // Units in the label: "Energy (kJ/kcal) 1680/400 504/120".
        let kj = line.range(of: "kj"), kcalLabel = line.range(of: "kcal")
        if let kj, let kcalLabel, plain.count >= 2 {
            let kcalFirst = kcalLabel.lowerBound < kj.lowerBound
            guard column < plain.count / 2 else { return nil }
            let pair = column * 2
            return kcalFirst ? plain[pair] : plain[pair + 1]
        }
        if kcalLabel != nil { return plain.indices.contains(column) ? plain[column] : nil }
        if kj != nil { return plain.indices.contains(column) ? plain[column] / 4.184 : nil }
        return nil
    }

    // MARK: Nutrients

    /// What a row names; `.salt` becomes sodium.
    enum Row: Equatable {
        case nutrient(NutrientKey)
        case salt

        static let sodium = Row.nutrient(.sodium)

        var nutrient: NutrientKey {
            if case let .nutrient(key) = self { return key }
            return .sodium
        }
    }

    /// Row labels, most specific first. Matched at the start of a line after "of which",
    /// "includes", "total" and bullets.
    static let rows: [(pattern: String, row: Row)] = [
        (#"^(saturated fat|saturates|saturated|sat\.? fat)"#, .nutrient(.saturatedFat)),
        (#"^trans\s?fat"#, .nutrient(.transFat)),
        (#"^(fat|lipids?)\b"#, .nutrient(.fat)),
        (#"^cholest"#, .nutrient(.cholesterol)),
        (#"^sodium"#, .nutrient(.sodium)),
        (#"^salt"#, .salt),
        (#"^(carbohydrates?|carbs?|carb\.)\b"#, .nutrient(.carbs)),
        (#"^(dietary )?(fiber|fibre)"#, .nutrient(.fiber)),
        (#"^sugars?\b"#, .nutrient(.sugars)),
        (#"^proteins?\b"#, .nutrient(.protein)),
        (#"^vit(amin|\.)?\s?d\b"#, .nutrient(.vitaminD)),
        (#"^calcium"#, .nutrient(.calcium)),
        (#"^iron"#, .nutrient(.iron)),
        (#"^potassium"#, .nutrient(.potassium)),
    ]

    /// The row a line names and the text after its label.
    static func nutrient(in line: String) -> (Row, String)? {
        let stripped = replace(#"^([-•·*–]\s*)*((of which|includes|incl\.?|total)\s+)*"#, in: line, with: "")
        for (pattern, row) in rows {
            if let range = stripped.range(of: pattern, options: .regularExpression) {
                return (row, String(stripped[range.upperBound...]))
            }
        }
        return nil
    }

    struct Amount: Equatable {
        var number: Double
        var unit: String?

        /// The amount in `row`'s unit: g, mg or mcg; vitamin D in IU is ÷ 40. Salt stays grams.
        /// Without a unit the number is taken in the row's own unit.
        func value(in row: Row) -> Double {
            switch row {
            case .salt: return grams
            case let .nutrient(key): return value(in: key)
            }
        }

        func value(in key: NutrientKey) -> Double {
            guard let unit else { return number }
            if unit == "iu" { return key == .vitaminD ? number / 40 : number }
            switch key.unit {
            case "mg": return grams * 1_000
            case "mcg": return grams * 1_000_000
            default: return grams
            }
        }

        private var grams: Double {
            switch unit {
            case "mg"?: return number / 1_000
            case "mcg"?: return number / 1_000_000
            default: return number
            }
        }
    }

    /// Numbers with their units, percentages dropped: `8g 10%` → [8 g]; `<1g` → [1 g].
    static func amounts(in text: String) -> [Amount] {
        guard let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s?(kcal|kj|mcg|mg|g|iu|%)?(?![a-z])"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let numberRange = Range(match.range(at: 1), in: text), let number = Double(text[numberRange]) else { return nil }
            let unit = Range(match.range(at: 2), in: text).map { String(text[$0]) }
            return unit == "%" ? nil : Amount(number: number, unit: unit)
        }
    }
}

/// One piece of recognised text with its box in normalised image coordinates (origin at the
/// bottom left, as Vision reports it).
public struct OCRFragment: Equatable, Sendable {
    public var text: String
    public var minX: Double
    public var minY: Double
    public var width: Double
    public var height: Double

    public init(text: String, minX: Double, minY: Double, width: Double, height: Double) {
        self.text = text
        self.minX = minX
        self.minY = minY
        self.width = width
        self.height = height
    }

    var midY: Double { minY + height / 2 }
}

/// Puts OCR fragments back into table rows: a nutrition table's label and its value columns
/// are often recognised as separate fragments. Fragments whose vertical centres fall within
/// half a line height of a row join it, left to right.
public enum OCRRows {
    public static func lines(from fragments: [OCRFragment]) -> [String] {
        grouped(fragments).map { $0.map(\.text).joined(separator: "  ") }
    }

    public static func grouped(_ fragments: [OCRFragment]) -> [[OCRFragment]] {
        var rows: [[OCRFragment]] = []
        for fragment in fragments.sorted(by: { $0.midY > $1.midY }) {
            if let index = rows.lastIndex(where: { row in
                let centre = row.map(\.midY).reduce(0, +) / Double(row.count)
                let height = row.map(\.height).max() ?? fragment.height
                return abs(centre - fragment.midY) < max(height, fragment.height) / 2
            }) {
                rows[index].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        return rows.map { row in
            row.sorted { $0.minX < $1.minX }
        }
    }
}

// MARK: - S5 Label

/// The label cover: aim and shoot, the reading in place, the values to use, or unreadable.
public enum LabelReadPhase: Equatable, Sendable {
    case capture
    case reading
    case result(NutritionLabelReading)
    case unreadable

    /// What a finished reading shows: values when the table had any, otherwise the error row.
    public static func after(_ reading: NutritionLabelReading) -> Self {
        reading.isEmpty ? .unreadable : .result(reading)
    }

    /// The label's lines light up in this order as they are read: calories, then fat, carbs
    /// and protein in the order they sit on a Nutrition Facts table.
    public static let highlightOrder: [NutrientKey] = [.energy, .fat, .carbs, .protein]

    /// The keys of `reading` that light, in order; a value the label lacks never lights.
    public static func highlights(for reading: NutritionLabelReading) -> [NutrientKey] {
        highlightOrder.filter { reading.values[$0] != nil }
    }

    /// The beat between two lines lighting (`label` in the prototype: 160 ms, then 170 ms apart).
    public static func highlightDelay(index: Int) -> Duration {
        .milliseconds(160 + index * 170)
    }

    /// The values pill rises once the last line has lit.
    public static let resultDelay: Duration = .milliseconds(900)

    /// The live scanner runs while the user can aim: it pauses while a still is on screen or a
    /// read runs, and runs again after an unreadable read, so the next shot comes from a live camera.
    public func pausesScanner(hasStill: Bool) -> Bool {
        if hasStill { return true }
        if case .reading = self { return true }
        return false
    }

    /// Once the values are read the shutter does nothing (the prototype's `if (el._read) return`);
    /// an unreadable read takes another shot.
    public var acceptsShutter: Bool {
        switch self {
        case .capture, .unreadable: true
        case .reading, .result: false
        }
    }
}
