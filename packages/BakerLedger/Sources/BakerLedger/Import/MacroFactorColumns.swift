import BakerNutrition
import Foundation

public enum MacroFactorHeaderError: LocalizedError, Equatable, Sendable {
    case dailySummary
    case invalidHeaders(missing: [String], unknown: [String], duplicates: [String])

    public var errorDescription: String? {
        switch self {
        case .dailySummary:
            return "This is a daily summary, not the food log."
        case let .invalidHeaders(missing, unknown, duplicates):
            var details = ["Unrecognized food log header."]
            if !missing.isEmpty { details.append("Missing: " + missing.joined(separator: ", ")) }
            if !unknown.isEmpty { details.append("Unknown: " + unknown.joined(separator: ", ")) }
            if !duplicates.isEmpty { details.append("Repeated: " + duplicates.joined(separator: ", ")) }
            return details.joined(separator: " ")
        }
    }
}

/// Compile the header once so record parsing is independent of column order.
struct MacroFactorColumns {
    private static let supported: [String: NutrientKey] = [
        "Calories (kcal)": .energy, "Fat (g)": .fat, "Carbs (g)": .carbs, "Protein (g)": .protein,
        "Alcohol (g)": .alcohol, "B12, Cobalamin (mcg)": .vitaminB12, "B1, Thiamine (mg)": .thiamin,
        "B2, Riboflavin (mg)": .riboflavin, "B3, Niacin (mg)": .niacin, "B6, Pyridoxine (mg)": .vitaminB6,
        "Caffeine (mg)": .caffeine, "Calcium (mg)": .calcium, "Cholesterol (mg)": .cholesterol,
        "Saturated Fat (g)": .saturatedFat, "Trans Fat (g)": .transFat, "Fiber (g)": .fiber,
        "Iron (mg)": .iron, "Magnesium (mg)": .magnesium, "Phosphorus (mg)": .phosphorus,
        "Potassium (mg)": .potassium, "Sodium (mg)": .sodium, "Sugars (g)": .sugars,
        "Sugars Added (g)": .addedSugars, "Vitamin A (mcg)": .vitaminA, "Vitamin C (mg)": .vitaminC,
        "Vitamin D (mcg)": .vitaminD, "Vitamin E (mg)": .vitaminE, "Vitamin K (mcg)": .vitaminK,
        "Zinc (mg)": .zinc,
    ]

    private static let unsupported: Set<String> = [
        "B5, Pantothenic Acid (mg)", "Choline (mg)", "Copper (mg)", "Cysteine (g)",
        "Monounsaturated Fat (g)", "Polyunsaturated Fat (g)", "Folate (mcg)", "Histidine (g)",
        "Isoleucine (g)", "Leucine (g)", "Lysine (g)", "Manganese (mg)", "Methionine (g)",
        "Omega-3 ALA (g)", "Omega-3 DHA (g)", "Omega-3 EPA (g)", "Omega-3 (g)", "Omega-6 (g)",
        "Phenylalanine (g)", "Selenium (mcg)", "Starch (g)", "Threonine (g)", "Tryptophan (g)",
        "Tyrosine (g)", "Valine (g)", "Water (g)",
    ]

    private static let metadata: Set<String> = ["Date", "Time", "Food Name", "Serving Size", "Serving Qty", "Serving Weight (g)"]
    private static let required = metadata.union(["Calories (kcal)", "Fat (g)", "Carbs (g)", "Protein (g)"])
    private static let signature = metadata.union(supported.keys).union(unsupported)

    let day, time, name, label, quantity, weight: Int
    let nutrients: [(index: Int, header: String, key: NutrientKey?)]
    let unknown: [String]
    let count: Int

    init(_ headers: [String]) throws {
        let present = Set(headers)
        let counts = Dictionary(grouping: headers, by: { $0 })
        let duplicates = counts.filter { $0.value.count > 1 }.keys.sorted()
        unknown = headers.filter { !Self.signature.contains($0) }
        guard duplicates.isEmpty, Self.required.isSubset(of: present),
              let day = headers.firstIndex(of: "Date"), let time = headers.firstIndex(of: "Time"),
              let name = headers.firstIndex(of: "Food Name"), let label = headers.firstIndex(of: "Serving Size"),
              let quantity = headers.firstIndex(of: "Serving Qty"), let weight = headers.firstIndex(of: "Serving Weight (g)") else {
            if duplicates.isEmpty, Self.isCompactSummary(present) { throw MacroFactorHeaderError.dailySummary }
            throw MacroFactorHeaderError.invalidHeaders(
                missing: Self.required.subtracting(present).sorted(),
                unknown: present.subtracting(Self.signature).sorted(),
                duplicates: duplicates
            )
        }

        self.day = day
        self.time = time
        self.name = name
        self.label = label
        self.quantity = quantity
        self.weight = weight
        count = headers.count
        nutrients = headers.enumerated().compactMap { index, header in
            (Self.metadata.contains(header) || !Self.signature.contains(header)) ? nil : (index, header, Self.supported[header])
        }
    }

    private static func isCompactSummary(_ headers: Set<String>) -> Bool {
        let common: Set<String> = [
            "Date", "Expenditure", "Steps", "Calories (kcal)", "Protein (g)", "Fat (g)", "Carbs (g)",
            "Target Calories (kcal)", "Target Protein (g)", "Target Fat (g)", "Target Carbs (g)",
        ]
        return ["kg", "lb", "lbs"].contains { unit in
            headers == common.union(["Weight (\(unit))", "Trend Weight (\(unit))"])
        }
    }
}
