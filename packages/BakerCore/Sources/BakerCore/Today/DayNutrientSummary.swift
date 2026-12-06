import BakerNutrition

extension NutritionTotals {
    var macroProfile: NutrientProfile {
        NutrientProfile([.energy: calories, .protein: protein, .carbs: carbs, .fat: fat])
    }
}

public struct DayNutrientSummary: Equatable, Sendable {
    public let logged: NutritionTotals
    public let entries: Int
    private let totals: NutrientProfile
    private let known: [NutrientKey: Int]

    public init(meals: [Meal]) {
        var entries = 0
        var totals = NutrientProfile()
        var known: [NutrientKey: Int] = [:]
        for meal in meals {
            let profiles = meal.itemNutrients.isEmpty ? [meal.totals.macroProfile] : meal.itemNutrients
            entries += profiles.count
            for profile in profiles {
                for (key, amount) in profile.values {
                    totals[key] = (totals[key] ?? 0) + amount
                    known[key, default: 0] += 1
                }
            }
        }
        logged = TodaySurfaceComposer.mealTotals(meals)
        self.entries = entries
        for (key, amount) in logged.macroProfile.values where known[key] != nil {
            totals[key] = amount
        }
        self.totals = totals
        self.known = known
    }

    public struct Row: Equatable, Sendable {
        public enum State: Sendable { case complete, partial, unknown }
        public let key: NutrientKey
        public let amount: Double?
        public let known: Int
        public let total: Int

        public var state: State {
            if known == 0 { return .unknown }
            return known == total ? .complete : .partial
        }

        func value(_ formatter: NutritionFormatter) -> String {
            guard let amount else { return "—" }
            let number = switch key {
            case .energy: formatter.calories(amount)
            case .protein, .carbs, .fat: formatter.macroAmount(amount)
            default: formatter.nutrientAmount(amount)
            }
            return "\(number) \(key.unit)"
        }

        func fraction(_ formatter: NutritionFormatter) -> String? {
            guard state == .partial else { return nil }
            return "\(formatter.integer(known))/\(formatter.integer(total))"
        }

        func spokenValue(_ formatter: NutritionFormatter, l10n: BakerLocalization) -> String {
            switch state {
            case .unknown: return l10n.text("nutrients.unknown")
            case .complete: return value(formatter)
            case .partial:
                let coverage = l10n.text("nutrients.coverage", values: [
                    "known": formatter.integer(known), "total": formatter.integer(total)
                ])
                return "\(value(formatter)), \(coverage)"
            }
        }
    }

    public func row(_ key: NutrientKey) -> Row {
        Row(key: key, amount: totals[key], known: known[key, default: 0], total: entries)
    }
}

enum DayNutrientGroup: String, CaseIterable {
    case macros, carbohydrate, fat, minerals, vitamins, other

    var nutrients: [NutrientKey] {
        switch self {
        case .macros: [.energy, .protein, .carbs, .fat]
        case .carbohydrate: [.fiber, .sugars, .addedSugars]
        case .fat: [.saturatedFat, .transFat, .cholesterol]
        case .minerals: [.sodium, .potassium, .calcium, .iron, .magnesium, .phosphorus, .zinc]
        case .vitamins: [.vitaminA, .vitaminC, .vitaminD, .vitaminE, .vitaminK, .thiamin, .riboflavin, .niacin, .vitaminB6, .folate, .vitaminB12]
        case .other: [.caffeine, .alcohol]
        }
    }
}
