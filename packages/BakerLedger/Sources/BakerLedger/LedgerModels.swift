import Foundation
import BakerNutrition

/// The on-device diary. Schema changes bump `LedgerDocument.currentSchemaVersion` and add a
/// step to `LedgerMigration` (reached through `LedgerDocument.migrated(from:version:)`); a newer
/// schema is never overwritten.
public struct LedgerDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 9

    public var training: TrainingState
    public var schemaVersion: Int
    public var profile: LedgerProfile?
    public var meals: [LedgerMeal]
    /// Deleted meal IDs and when they were deleted, so imports and future sync cannot resurrect them.
    public var deletedMeals: [String: Date]
    /// App preferences that should survive export/import (theme, units…).
    public var preferences: [String: String]
    /// Foods the user added (label scans, Open Food Facts lookups, typed foods). They travel
    /// with backups so meals logged from them stay re-loggable on another device.
    public var customFoods: [LedgerFood]
    /// Deletions travel with backups so older exports cannot restore removed foods.
    public var deletedCustomFoods: [String: Date]

    public var recipes: [LedgerRecipe]
    public var deletedRecipes: [String: Date]

    public init(profile: LedgerProfile? = nil, meals: [LedgerMeal] = [], deletedMeals: [String: Date] = [:],
                preferences: [String: String] = [:], customFoods: [LedgerFood] = [],
                recipes: [LedgerRecipe] = []) {
        training = TrainingState()
        schemaVersion = Self.currentSchemaVersion
        self.profile = profile
        self.meals = meals
        self.deletedMeals = deletedMeals
        self.preferences = preferences
        self.customFoods = customFoods
        self.deletedCustomFoods = [:]
        self.recipes = recipes
        self.deletedRecipes = [:]
    }

    public static let empty = LedgerDocument()
}

/// Profile and goals. Enum-like values are stored as their raw strings so the diary does not
/// depend on app-layer types; the app adapter validates them.
public struct LedgerProfile: Codable, Equatable, Sendable {
    public var name: String
    public var gender: String
    public var birthYear: Int
    public var heightCm: Double
    public var weightKg: Double
    public var activityLevel: String
    public var goal: String
    public var calorieGoal: Int
    public var proteinGoal: Int
    public var carbsGoal: Int
    public var fatGoal: Int
    public var onboardingComplete: Bool
    public var updatedAt: Date
    public var createdAt: Date?
    public var calorieTargetCustomised: Bool
    public var suggestedCalorieGoal: Int
    public var weightEntries: [LedgerWeightEntry]
    /// The weekly change the user chose, in kilograms a week (negative to lose), inside
    /// `EnergyGoalTerms.weeklyChangeRange(goal:)`. Nil means the goal's default pace.
    /// Added in schema 8; older profiles have none.
    public var weeklyWeightChangeKg: Double?

    public init(name: String, gender: String, birthYear: Int, heightCm: Double, weightKg: Double, activityLevel: String,
                goal: String, calorieGoal: Int, proteinGoal: Int, carbsGoal: Int, fatGoal: Int,
                onboardingComplete: Bool, updatedAt: Date, createdAt: Date? = nil,
                calorieTargetCustomised: Bool = false, suggestedCalorieGoal: Int? = nil, weightEntries: [LedgerWeightEntry] = [],
                weeklyWeightChangeKg: Double? = nil) {
        self.name = name
        self.gender = gender
        self.birthYear = birthYear
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.activityLevel = activityLevel
        self.goal = goal
        self.calorieGoal = calorieGoal
        self.proteinGoal = proteinGoal
        self.carbsGoal = carbsGoal
        self.fatGoal = fatGoal
        self.onboardingComplete = onboardingComplete
        self.updatedAt = updatedAt
        self.createdAt = createdAt
        self.calorieTargetCustomised = calorieTargetCustomised
        self.suggestedCalorieGoal = suggestedCalorieGoal ?? calorieGoal
        self.weightEntries = weightEntries
        self.weeklyWeightChangeKg = weeklyWeightChangeKg
    }

    private enum CodingKeys: String, CodingKey {
        case name, gender, birthYear, heightCm, weightKg, activityLevel, goal, calorieGoal, proteinGoal, carbsGoal, fatGoal,
             onboardingComplete, updatedAt, createdAt, calorieTargetCustomised, suggestedCalorieGoal, weightEntries,
             weeklyWeightChangeKg
    }

    /// Reads every field as the synthesized decoder would, except the pace: one that is
    /// missing, not a number, outside its goal's range or of the wrong sign reads as nil
    /// (the goal's default), so a bad pace never makes the diary unreadable.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        gender = try container.decode(String.self, forKey: .gender)
        birthYear = try container.decode(Int.self, forKey: .birthYear)
        heightCm = try container.decode(Double.self, forKey: .heightCm)
        weightKg = try container.decode(Double.self, forKey: .weightKg)
        activityLevel = try container.decode(String.self, forKey: .activityLevel)
        goal = try container.decode(String.self, forKey: .goal)
        calorieGoal = try container.decode(Int.self, forKey: .calorieGoal)
        proteinGoal = try container.decode(Int.self, forKey: .proteinGoal)
        carbsGoal = try container.decode(Int.self, forKey: .carbsGoal)
        fatGoal = try container.decode(Int.self, forKey: .fatGoal)
        onboardingComplete = try container.decode(Bool.self, forKey: .onboardingComplete)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        calorieTargetCustomised = try container.decode(Bool.self, forKey: .calorieTargetCustomised)
        suggestedCalorieGoal = try container.decode(Int.self, forKey: .suggestedCalorieGoal)
        weightEntries = try container.decode([LedgerWeightEntry].self, forKey: .weightEntries)
        let pace = (try? container.decodeIfPresent(Double.self, forKey: .weeklyWeightChangeKg)) ?? nil
        weeklyWeightChangeKg = EnergyGoalTerms.validWeeklyChange(pace, goal: goal)
    }
}

/// One logged weight per local calendar day; update timestamps resolve backup conflicts.
public struct LedgerWeightEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { day }
    public var day: String
    public var kg: Double
    public var updatedAt: Date
    public init(day: String, kg: Double, updatedAt: Date) { self.day = day; self.kg = kg; self.updatedAt = updatedAt }
    public static func merging(_ first: [Self], _ second: [Self]) -> [Self] {
        var byDay: [String: Self] = [:]
        for entry in first + second {
            if byDay[entry.day].map({ $0.updatedAt >= entry.updatedAt }) != true { byDay[entry.day] = entry }
        }
        return byDay.values.sorted { $0.day < $1.day }
    }
}

public struct LedgerMeal: Codable, Equatable, Identifiable, Sendable {
    /// Stable across devices and exports; imported IDs are preserved.
    public var id: String
    /// Calendar day the meal counts toward, `yyyy-MM-dd` in the user's calendar when logged.
    public var day: String
    public var createdAt: Date
    public var updatedAt: Date
    public var mealType: String
    public var source: String
    public var name: String
    public var dishSlug: String?
    public var portionDescription: String
    public var confidence: Double?
    public var totals: NutritionValues
    public var items: [LedgerMealItem]
    public var photo: LedgerPhoto?
    public var provenance: LedgerProvenance

    public init(id: String, day: String, createdAt: Date, updatedAt: Date, mealType: String, source: String,
                name: String, dishSlug: String? = nil, portionDescription: String = "",
                confidence: Double? = nil, totals: NutritionValues, items: [LedgerMealItem] = [],
                photo: LedgerPhoto? = nil, provenance: LedgerProvenance) {
        self.id = id
        self.day = day
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.mealType = mealType
        self.source = source
        self.name = name
        self.dishSlug = dishSlug
        self.portionDescription = portionDescription
        self.confidence = confidence
        self.totals = totals
        self.items = items
        self.photo = photo
        self.provenance = provenance
    }
}

public struct LedgerMealItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// The food the item was logged from: `fdc:…`, `custom:…`, `off:…`, or `seed:…` from the
    /// retired catalog (schemas 1–3 called this `ingredientId`). Nil for items without a source food.
    public var foodId: String?
    public var name: String
    /// `small`, `medium` or `large` on meals scanned with the retired seed catalog; kept so
    /// they decode. New items leave it nil.
    public var portionBucket: String?
    public var grams: Double
    public var gramsSource: String
    /// Calories and macros per 100 g as saved; corrections recompute from these.
    public var per100g: NutritionValues
    public var totals: NutritionValues
    public var confidence: Double?
    /// The household measure chosen when logging, e.g. `1 cup`, and how many of it.
    public var servingLabel: String?
    public var servingQuantity: Double?
    /// Every known nutrient per 100 g as saved (food-bank items). Absent on older items.
    public var nutrientsPer100g: NutrientProfile?
    /// Every known nutrient for `grams`, scaled from `nutrientsPer100g`.
    public var nutrients: NutrientProfile?
    /// What the model said for an analysed item: its description and gram estimate, kept
    /// beside the food and grams the user saved. Absent on searched items and older meals.
    public var perceived: PerceivedItem?

    public init(id: String, foodId: String?, name: String, portionBucket: String?,
                grams: Double, gramsSource: String, per100g: NutritionValues, totals: NutritionValues, confidence: Double? = nil,
                servingLabel: String? = nil, servingQuantity: Double? = nil,
                nutrientsPer100g: NutrientProfile? = nil, nutrients: NutrientProfile? = nil, perceived: PerceivedItem? = nil) {
        self.id = id
        self.foodId = foodId
        self.name = name
        self.portionBucket = portionBucket
        self.grams = grams
        self.gramsSource = gramsSource
        self.per100g = per100g
        self.totals = totals
        self.confidence = confidence
        self.servingLabel = servingLabel
        self.servingQuantity = servingQuantity
        self.nutrientsPer100g = nutrientsPer100g
        self.nutrients = nutrients
        self.perceived = perceived
    }
}

public extension LedgerMealItem {
    /// Calories and macros for `grams` from per-100 g values, rounded the way the diary rounds:
    /// whole calories, macros to 0.1 g.
    static func totals(per100g: NutritionValues, grams: Double) -> NutritionValues {
        NutritionValues(
            calories: LedgerRounding.jsRound(per100g.calories * grams / 100),
            protein: LedgerRounding.roundTo(per100g.protein * grams / 100, digits: 1),
            carbs: LedgerRounding.roundTo(per100g.carbs * grams / 100, digits: 1),
            fat: LedgerRounding.roundTo(per100g.fat * grams / 100, digits: 1)
        )
    }

    /// Every nutrient for `grams`, kept to three decimals so milligram and microgram values survive.
    static func nutrients(per100g: NutrientProfile, grams: Double) -> NutrientProfile {
        var scaled = NutrientProfile()
        for (key, value) in per100g.values {
            scaled[key] = LedgerRounding.roundTo(value * grams / 100, digits: 3)
        }
        return scaled
    }

    /// The item at a new weight: totals and the nutrient profile recompute from saved per-100 g values.
    func reweighed(grams: Double) -> LedgerMealItem {
        var item = self
        if let quantity = servingQuantity, self.grams > 0 {
            // The serving keeps its label; the quantity follows the weight.
            item.servingQuantity = LedgerRounding.roundTo(quantity * grams / self.grams, digits: 2)
        }
        item.grams = grams
        item.totals = Self.totals(per100g: per100g, grams: grams)
        item.nutrients = nutrientsPer100g.map { Self.nutrients(per100g: $0, grams: grams) }
        return item
    }
}

public extension LedgerMeal {
    /// A new diary entry keeps the saved nutrition. An imported original remains the import of record.
    func copiedAsNewEntry(id: String, day: String, createdAt: Date, updatedAt: Date) -> LedgerMeal {
        var copy = self
        copy.id = id
        copy.day = day
        copy.createdAt = createdAt
        copy.updatedAt = updatedAt
        copy.provenance.legacyRevision = nil
        if copy.provenance.calculator == .imported { copy.provenance.calculator = .userEntered }
        for index in copy.items.indices { copy.items[index].id = "\(id)-\(index)" }
        return copy
    }

    /// A meal total is the sum of its items, macros rounded to 0.1 g.
    static func totals(of items: [LedgerMealItem]) -> NutritionValues {
        let sum = items.reduce(NutritionValues.zero) { total, item in
            NutritionValues(calories: total.calories + item.totals.calories, protein: total.protein + item.totals.protein,
                            carbs: total.carbs + item.totals.carbs, fat: total.fat + item.totals.fat)
        }
        return NutritionValues(
            calories: sum.calories,
            protein: LedgerRounding.sqliteRound(sum.protein, digits: 1),
            carbs: LedgerRounding.sqliteRound(sum.carbs, digits: 1),
            fat: LedgerRounding.sqliteRound(sum.fat, digits: 1)
        )
    }
}

/// A food the user added, stored in the diary with nutrients per 100 g.
public struct LedgerFood: Codable, Equatable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable {
        case openFoodFacts = "open_food_facts"
        case labelScan = "label_scan"
        case user
        case imported
    }

    /// `custom:<uuid>` or `off:<gtin>`.
    public var id: String
    public var name: String
    public var brand: String?
    /// The GTIN the food was found or scanned by.
    public var barcode: String?
    public var source: Source
    /// Per 100 g. A missing key means unknown, not zero.
    public var nutrients: NutrientProfile
    /// Household measures; `100 g` is always offered by the app even when absent here.
    public var portions: [FoodPortion]
    public var createdAt: Date
    public var updatedAt: Date

    public static let idPrefixes = ["custom:", "off:"]

    public init(id: String, name: String, brand: String? = nil, barcode: String? = nil, source: Source,
                nutrients: NutrientProfile, portions: [FoodPortion] = [], createdAt: Date, updatedAt: Date) {
        self.id = id
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.source = source
        self.nutrients = nutrients
        self.portions = portions
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// A photo stored once by content hash under the ledger's `photos/` directory.
public struct LedgerPhoto: Codable, Equatable, Hashable, Sendable {
    public var sha256: String
    public var contentType: String
    public var byteCount: Int

    public static let supportedContentTypes: Set<String> = ["image/jpeg", "image/png"]

    public var fileName: String { "\(sha256).\(contentType == "image/png" ? "png" : "jpg")" }

    public init(sha256: String, contentType: String, byteCount: Int) {
        self.sha256 = sha256
        self.contentType = contentType
        self.byteCount = byteCount
    }
}

/// Where a meal's nutrition came from. Saved values are never recalculated silently.
public struct LedgerProvenance: Codable, Equatable, Sendable {
    public enum Calculator: String, Codable, Sendable {
        /// Computed on this device by BakerNutrition.
        case device
        /// Imported from a Sorati-era hosted diary (kept so old backups decode).
        case legacyServer = "legacy_server"
        /// Entered by the user without device calculation.
        case userEntered = "user_entered"
        /// Nutrition carried over from a MacroFactor export the user chose and reviewed on the device.
        case imported
    }

    public var calculator: Calculator
    public var catalogVersions: CatalogVersions?
    /// Optional AI provider/model that produced the perception, for the user's own records.
    public var perceptionModel: String?
    public var legacyScanEventId: String?
    /// Compatibility revision preserved when decoding older diaries. Cleared by the first
    /// on-device edit, so a later migration run never overwrites the user's change.
    public var legacyRevision: String?

    public init(calculator: Calculator, catalogVersions: CatalogVersions? = nil, perceptionModel: String? = nil,
                legacyScanEventId: String? = nil, legacyRevision: String? = nil) {
        self.calculator = calculator
        self.catalogVersions = catalogVersions
        self.perceptionModel = perceptionModel
        self.legacyScanEventId = legacyScanEventId
        self.legacyRevision = legacyRevision
    }
}

public enum LedgerDay {
    /// `yyyy-MM-dd` for `date` in `timeZone`, using the Gregorian calendar regardless of user locale.
    public static func string(for date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    public static func isValid(_ day: String) -> Bool {
        let parts = day.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ $0.allSatisfy { ("0"..."9").contains($0) } }), parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let dayOfMonth = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(dayOfMonth) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth)).map {
            calendar.component(.day, from: $0) == dayOfMonth
        } ?? false
    }
}
