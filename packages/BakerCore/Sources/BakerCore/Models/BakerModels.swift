import Foundation
import BakerNutrition
import BakerLedger

/// ISO-8601 diary timestamps may carry fractional
/// seconds ("2026-10-08T07:45:06.112Z"), which a default `ISO8601DateFormatter`
/// rejects — so parse the fractional form first, then the plain form.
public enum BakerTimestamp {
    /// Made once: Today parses every meal's time on each redraw (ISO8601DateFormatter is thread-safe).
    private static let fractionalParser: ISO8601DateFormatter = {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return parser
    }()
    private static let plainParser = ISO8601DateFormatter()

    public static func date(from value: String) -> Date? {
        fractionalParser.date(from: value) ?? plainParser.date(from: value)
    }

    /// `YYYY-MM-DDTHH:MM:SS.sssZ`, the form the diary stores and compares.
    public static func string(from date: Date) -> String {
        fractionalParser.string(from: date)
    }
}

public enum FontPreference: String, Codable, CaseIterable, Sendable {
    case editorial, system, book, rounded
}

public enum TextSizePreference: String, Codable, CaseIterable, Sendable {
    case system, small, standard, large, extraLarge
}

public enum ThemePreference: String, Codable, CaseIterable, Sendable {
    case light
    case dark
    case system
}

public enum Gender: String, Codable, CaseIterable, Sendable {
    case male
    case female
}

public enum ActivityLevel: String, Codable, CaseIterable, Sendable {
    case sedentary
    case light
    case moderate
    case active
}

public enum Goal: String, Codable, CaseIterable, Sendable {
    case lose
    case maintain
    case gain
}

public enum MealType: String, Codable, CaseIterable, Sendable {
    case breakfast
    case lunch
    case dinner
    case snack
}

public enum MealSource: String, Codable, CaseIterable, Sendable {
    case ai
    case manual
}

public typealias NutritionTotals = NutritionValues

public struct Profile: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var gender: Gender
    public var birthYear: Int
    public var heightCm: Double
    public var weightKg: Double
    public var activityLevel: ActivityLevel
    public var goal: Goal
    public var calorieGoal: Int
    public var proteinGoal: Int
    public var carbsGoal: Int
    public var fatGoal: Int
    public var onboardingComplete: Bool
    public var theme: ThemePreference
    public var calorieTargetCustomised: Bool?
    public var suggestedCalorieGoal: Int?
    public var weightEntries: [LedgerWeightEntry]?
    public var createdAt: Date?
    /// The weekly change the user chose (kg, negative to lose). Nil means the goal's
    /// default pace; see ``GoalValidationPolicy/storedWeeklyChangeKg(_:for:)``.
    public var weeklyWeightChangeKg: Double?

    public init(
        id: String,
        name: String,
        gender: Gender,
        birthYear: Int,
        heightCm: Double,
        weightKg: Double,
        activityLevel: ActivityLevel,
        goal: Goal,
        calorieGoal: Int,
        proteinGoal: Int,
        carbsGoal: Int,
        fatGoal: Int,
        onboardingComplete: Bool,
        theme: ThemePreference,
        calorieTargetCustomised: Bool? = nil,
        suggestedCalorieGoal: Int? = nil,
        weightEntries: [LedgerWeightEntry]? = nil,
        createdAt: Date? = nil,
        weeklyWeightChangeKg: Double? = nil
    ) {
        self.id = id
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
        self.theme = theme
        self.calorieTargetCustomised = calorieTargetCustomised
        self.suggestedCalorieGoal = suggestedCalorieGoal
        self.weightEntries = weightEntries
        self.createdAt = createdAt
        self.weeklyWeightChangeKg = weeklyWeightChangeKg
    }
}

public struct DailyLog: Equatable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var date: String
    public var totals: NutritionTotals
    public var scanCount: Int
    /// Derived diary count, not a persisted ledger field. Nil supports old fixtures.
    public var mealCount: Int?

    public init(id: String, userId: String, date: String, totals: NutritionTotals, scanCount: Int, mealCount: Int? = nil) {
        self.id = id
        self.userId = userId
        self.date = date
        self.totals = totals
        self.scanCount = scanCount
        self.mealCount = mealCount
    }
}

public struct Meal: Equatable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var dailyLogId: String
    public var scanEventId: String?
    public var mealType: MealType
    public var name: String
    public var photoURL: URL?
    /// Screen-only consumed profiles from the diary.
    public var itemNutrients: [NutrientProfile] = []
    public var totals: NutritionTotals
    public var portionDescription: String
    public var source: MealSource
    public var confidence: Double?
    public var createdAt: String

    public init(
        id: String,
        userId: String,
        dailyLogId: String,
        scanEventId: String? = nil,
        mealType: MealType,
        name: String,
        photoURL: URL? = nil,
        totals: NutritionTotals,
        portionDescription: String,
        source: MealSource,
        confidence: Double? = nil,
        createdAt: String
    ) {
        self.id = id
        self.userId = userId
        self.dailyLogId = dailyLogId
        self.scanEventId = scanEventId
        self.mealType = mealType
        self.name = name
        self.photoURL = photoURL
        self.totals = totals
        self.portionDescription = portionDescription
        self.source = source
        self.confidence = confidence
        self.createdAt = createdAt
    }
}

public struct NewMeal: Equatable, Sendable {
    public var id: String?
    public var createdAt: String?
    public var dailyLogId: String
    public var scanEventId: String?
    public var mealType: MealType
    public var name: String
    public var photoURL: URL?
    public var totals: NutritionTotals
    public var portionDescription: String
    public var source: MealSource
    public var confidence: Double?

    public init(
        dailyLogId: String,
        scanEventId: String? = nil,
        mealType: MealType,
        name: String,
        photoURL: URL? = nil,
        totals: NutritionTotals,
        portionDescription: String,
        source: MealSource,
        confidence: Double? = nil,
        id: String? = nil,
        createdAt: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.dailyLogId = dailyLogId
        self.scanEventId = scanEventId
        self.mealType = mealType
        self.name = name
        self.photoURL = photoURL
        self.totals = totals
        self.portionDescription = portionDescription
        self.source = source
        self.confidence = confidence
    }
}

public struct MealItem: Equatable, Identifiable, Sendable {
    public var id: String
    public var mealId: String
    public var ingredientId: String?
    public var displayName: String
    public var grams: Double
    public var gramsSource: String
    public var per100g: NutritionTotals
    public var totals: NutritionTotals
    public var resolutionConfidence: Double?
    public var createdAt: String?
    public var updatedAt: String?
    /// Household measure and count for food-bank items, e.g. `1 cup` × 1.5.
    public var servingLabel: String?
    public var servingQuantity: Double?
    /// What the model said for an analysed item (its description and grams).
    public var perceived: PerceivedItem?
    /// Where the item's food came from when the diary knows (a label read on the device, a
    /// barcode). Nil for food-bank foods and foods typed in.
    public var foodOrigin: MealItemSource?

    public init(
        id: String,
        mealId: String,
        ingredientId: String?,
        displayName: String,
        grams: Double,
        gramsSource: String,
        per100g: NutritionTotals,
        totals: NutritionTotals,
        resolutionConfidence: Double?,
        createdAt: String? = nil,
        updatedAt: String? = nil,
        servingLabel: String? = nil,
        servingQuantity: Double? = nil,
        perceived: PerceivedItem? = nil
    ) {
        self.id = id
        self.mealId = mealId
        self.ingredientId = ingredientId
        self.displayName = displayName
        self.grams = grams
        self.gramsSource = gramsSource
        self.per100g = per100g
        self.totals = totals
        self.resolutionConfidence = resolutionConfidence
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.servingLabel = servingLabel
        self.servingQuantity = servingQuantity
        self.perceived = perceived
    }
}

public extension NewMeal {
    init(prefilling meal: Meal) {
        self.init(dailyLogId: meal.dailyLogId, scanEventId: meal.scanEventId, mealType: meal.mealType,
                  name: meal.name, photoURL: meal.photoURL, totals: meal.totals, portionDescription: meal.portionDescription,
                  source: meal.source, confidence: meal.confidence)
    }
}
