import Foundation
import BakerLedger
import BakerNutrition

public struct CalorieInput: Equatable, Sendable {
    public var gender: Gender
    public var birthYear: Int
    public var heightCm: Double
    public var weightKg: Double
    public var activityLevel: ActivityLevel
    public var goal: Goal
    /// A weekly change the user chose on the pace scale (kg, negative to lose);
    /// nil keeps the goal's shipped default.
    public var weeklyChangeOverride: Double?

    public init(
        gender: Gender,
        birthYear: Int,
        heightCm: Double,
        weightKg: Double,
        activityLevel: ActivityLevel,
        goal: Goal,
        weeklyChangeOverride: Double? = nil
    ) {
        self.gender = gender
        self.birthYear = birthYear
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.activityLevel = activityLevel
        self.goal = goal
        self.weeklyChangeOverride = weeklyChangeOverride
    }

    /// A saved profile's inputs, with its stored pace (nil keeps the goal's default).
    public init(profile: Profile) {
        self.init(gender: profile.gender, birthYear: profile.birthYear, heightCm: profile.heightCm,
                  weightKg: profile.weightKg, activityLevel: profile.activityLevel, goal: profile.goal,
                  weeklyChangeOverride: GoalValidationPolicy.storedWeeklyChangeKg(profile.weeklyWeightChangeKg, for: profile.goal))
    }
}

public struct CalorieGoals: Equatable, Sendable {
    public var calorieGoal: Int
    public var proteinGoal: Int
    public var carbsGoal: Int
    public var fatGoal: Int

    public init(calorieGoal: Int, proteinGoal: Int, carbsGoal: Int, fatGoal: Int) {
        self.calorieGoal = calorieGoal
        self.proteinGoal = proteinGoal
        self.carbsGoal = carbsGoal
        self.fatGoal = fatGoal
    }
}

public enum NutritionCalendar {
    public static func currentGregorianYear(now: Date = Date()) -> Int {
        Calendar(identifier: .gregorian).component(.year, from: now)
    }
}

public enum OnboardingCompletionError: Error, Equatable, Sendable {
    case incompleteDraft
    case missingProfileService
    /// The floor holds the draft's target; a pace is never stored with a clamped target (D8).
    case heldAtFloor
}

public enum OnboardingNumericInput: Sendable {
    public static func birthYear(from rawValue: String) -> Int? {
        guard let value = integer(from: rawValue),
              OnboardingDraft.birthYearRange.contains(value) else {
            return nil
        }
        return value
    }

    public static func heightCm(from rawValue: String) -> Double? {
        guard let value = decimal(from: rawValue),
              OnboardingDraft.heightRange.contains(value) else {
            return nil
        }
        return value
    }

    public static func weightKg(from rawValue: String) -> Double? {
        guard let value = decimal(from: rawValue),
              OnboardingDraft.weightRange.contains(value) else {
            return nil
        }
        return value
    }

    public static func integer(from rawValue: String) -> Int? {
        guard let value = decimal(from: rawValue),
              value.rounded() == value else {
            return nil
        }
        return Int(exactly: value)
    }

    public static func decimal(from rawValue: String) -> Double? {
        BakerDecimalParser.parse(rawValue)
    }

}

public enum ManualNutritionInput: Sendable {
    public static let caloriesRange = 1.0...2_500.0
    public static let proteinRange = 0.0...180.0
    public static let carbsRange = 0.0...250.0
    public static let fatRange = 0.0...140.0

    public static func quickEnergy(calories: Double, protein: Double, carbs: Double, fat: Double) -> Double {
        calories > 0 ? calories : (4 * protein + 4 * carbs + 9 * fat).rounded()
    }

    public static func keypadText(_ current: String, pressing key: String, decimal: Bool, limit: Double) -> String? {
        if key == "⌫" { return current.isEmpty ? nil : String(current.dropLast()) }
        if key == "." {
            guard decimal, !current.contains(".") else { return nil }
            return current.isEmpty ? "0." : current + "."
        }
        guard key.count == 1, "0123456789".contains(key), current.filter(\.isNumber).count < 4 else { return nil }
        if let dot = current.firstIndex(of: "."), current.index(after: dot) != current.endIndex { return nil }
        let result = current == "0" ? key : current + key
        guard let number = Double(result), number <= limit else { return nil }
        return result
    }

    public static func calories(from rawValue: String) -> Double? {
        value(from: rawValue, in: caloriesRange)
    }

    public static func protein(from rawValue: String) -> Double? {
        value(from: rawValue, in: proteinRange)
    }

    public static func carbs(from rawValue: String) -> Double? {
        value(from: rawValue, in: carbsRange)
    }

    public static func fat(from rawValue: String) -> Double? {
        value(from: rawValue, in: fatRange)
    }

    /// Ingredient corrections must be more than 0 and at most
    /// 5000 grams.
    public static let correctionGramsLimit = 5_000.0

    public static func correctionGrams(from rawValue: String) -> Double? {
        guard let value = OnboardingNumericInput.decimal(from: rawValue),
              value > 0,
              value <= correctionGramsLimit else {
            return nil
        }
        return value
    }

    /// Matches the diary’s item correction: grams round to one decimal, then
    /// per-100g values scale with calories rounded to whole numbers and macros
    /// to one decimal. The diary recomputes saved totals from stored per-100g values.
    public static func correctedTotals(per100g: NutritionTotals, grams: Double) -> NutritionTotals {
        func roundToTenth(_ value: Double) -> Double {
            (value * 10).rounded() / 10
        }
        let roundedGrams = roundToTenth(grams)
        return NutritionTotals(
            calories: (per100g.calories * roundedGrams / 100).rounded(),
            protein: roundToTenth(per100g.protein * roundedGrams / 100),
            carbs: roundToTenth(per100g.carbs * roundedGrams / 100),
            fat: roundToTenth(per100g.fat * roundedGrams / 100)
        )
    }

    private static func value(from rawValue: String, in range: ClosedRange<Double>) -> Double? {
        guard let value = OnboardingNumericInput.decimal(from: rawValue),
              range.contains(value) else {
            return nil
        }
        return value
    }
}

public struct OnboardingDraft: Equatable, Sendable {
    public static let birthYearRange = 1935...2015
    public static let heightRange = 50.0...300.0
    public static let weightRange = 20.0...500.0
    public static let defaultBirthYear = 1990
    public static let defaultHeightCm = 170.0
    public static let defaultWeightKg = 70.0
    public static let projectionWeeks = 8.0

    public var gender: Gender?
    public var birthYear: Int
    public var heightCm: Double?
    public var weightKg: Double?
    public var activityLevel: ActivityLevel?
    public var goal: Goal? { didSet { pace = nil } }
    public private(set) var pace: Double?
    public var pendingWeighIn: LedgerWeightEntry? = nil

    public init(
        gender: Gender? = nil,
        birthYear: Int = Self.defaultBirthYear,
        heightCm: Double? = nil,
        weightKg: Double? = nil,
        activityLevel: ActivityLevel? = nil,
        goal: Goal? = nil,
        pendingWeighIn: LedgerWeightEntry? = nil
    ) {
        self.gender = gender
        self.birthYear = Self.clamp(birthYear, to: Self.birthYearRange)
        self.heightCm = heightCm.map { Self.clamp($0, to: Self.heightRange) }
        self.weightKg = weightKg.map { Self.clamp($0, to: Self.weightRange) }
        self.activityLevel = activityLevel
        self.goal = goal
        self.pendingWeighIn = pendingWeighIn
    }

    /// A saved profile as a draft, with its stored pace on the scale.
    public init(profile: Profile) {
        self.init(
            gender: profile.gender,
            birthYear: profile.birthYear,
            heightCm: profile.heightCm,
            weightKg: profile.weightKg,
            activityLevel: profile.activityLevel,
            goal: profile.goal
        )
        pace = GoalValidationPolicy.storedWeeklyChangeKg(profile.weeklyWeightChangeKg, for: profile.goal).map(abs)
    }

    public var bodyMeasurementsAreValid: Bool {
        guard let heightCm, let weightKg else {
            return false
        }
        return Self.heightRange.contains(heightCm) && Self.weightRange.contains(weightKg)
    }

    public var isComplete: Bool {
        calorieInput != nil
    }

    public var calorieInput: CalorieInput? {
        guard let gender,
              let heightCm,
              let weightKg,
              let activityLevel,
              let goal,
              bodyMeasurementsAreValid else {
            return nil
        }

        var input = CalorieInput(
            gender: gender,
            birthYear: birthYear,
            heightCm: heightCm,
            weightKg: weightKg,
            activityLevel: activityLevel,
            goal: goal
        )
        if pace != nil { input.weeklyChangeOverride = weeklyWeightChangeKg }
        return input
    }

    public func canAdvance(from route: OnboardingRoute) -> Bool {
        switch route {
        case .gender:
            return gender != nil
        case .birthYear:
            return Self.birthYearRange.contains(birthYear)
        case .body:
            return bodyMeasurementsAreValid
        case .activity:
            return activityLevel != nil
        case .goal:
            return goal != nil
        case .goalValidation, .progressProjection, .summary:
            return isComplete
        case .ready:
            return true
        }
    }

    public func calorieGoals(currentYear: Int = NutritionCalendar.currentGregorianYear()) -> CalorieGoals? {
        calorieInput.map { NutritionGoalCalculator.calculate(input: $0, currentYear: currentYear) }
    }

    public var weeklyWeightChangeKg: Double? {
        guard let goal else {
            return nil
        }

        if let pace { return goal == .lose ? -pace : pace }
        return GoalValidationPolicy.weeklyWeightChangeKg(for: goal)
    }

    public mutating func setPace(_ value: Double) {
        guard let goal, let range = OnboardingPresentation.paceRange(for: goal), value.isFinite else { return }
        pace = min(range.upperBound, max(range.lowerBound, (value * 100).rounded() / 100))
    }

    public static func projectionDate(from start: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .weekOfYear, value: Int(projectionWeeks), to: start) ?? start
    }

    /// The weekly change the target actually allows: (target − maintenance) at
    /// 1,000 kcal a day per kg a week, so a target held at the floor projects the
    /// slower change it can deliver. Keep projects no change.
    public func projectedWeeklyChangeKg(currentYear: Int = NutritionCalendar.currentGregorianYear()) -> Double? {
        guard let goal else { return nil }
        if goal == .maintain { return 0 }
        guard let calorieInput else { return weeklyWeightChangeKg }
        let terms = NutritionGoalCalculator.terms(input: calorieInput, currentYear: currentYear)
        return Double(terms.target - terms.maintenance) / NutritionGoalCalculator.kcalPerWeeklyKg
    }

    public func projectedWeightKg(currentYear: Int = NutritionCalendar.currentGregorianYear()) -> Double? {
        guard let weightKg, let change = projectedWeeklyChangeKg(currentYear: currentYear) else {
            return nil
        }

        return ((weightKg + change * Self.projectionWeeks) * 10).rounded() / 10
    }

    public var projectedWeightKg: Double? { projectedWeightKg() }

    public mutating func setBirthYear(_ birthYear: Int) {
        self.birthYear = Self.clamp(birthYear, to: Self.birthYearRange)
    }

    public mutating func setHeightCm(_ heightCm: Double) {
        self.heightCm = Self.clamp(heightCm, to: Self.heightRange)
    }

    public mutating func setWeightKg(_ weightKg: Double) {
        self.weightKg = Self.clamp(weightKg, to: Self.weightRange)
    }

    public func completedProfile(
        from baseProfile: Profile,
        theme: ThemePreference,
        currentYear: Int = NutritionCalendar.currentGregorianYear()
    ) -> Profile? {
        completedProfile(
            userId: baseProfile.id,
            name: baseProfile.name,
            theme: theme,
            currentYear: currentYear
        )
    }

    public func completedProfile(
        userId: String,
        name: String = "",
        theme: ThemePreference,
        currentYear: Int = NutritionCalendar.currentGregorianYear()
    ) -> Profile? {
        guard let input = calorieInput else {
            return nil
        }

        // The chosen pace is stored, so the target is the calculation for these inputs,
        // not a customised one; a later edit recomputes it from the same pace.
        let goals = NutritionGoalCalculator.calculate(input: input, currentYear: currentYear)
        return Profile(
            id: userId,
            name: name,
            gender: input.gender,
            birthYear: input.birthYear,
            heightCm: input.heightCm,
            weightKg: input.weightKg,
            activityLevel: input.activityLevel,
            goal: input.goal,
            calorieGoal: goals.calorieGoal,
            proteinGoal: goals.proteinGoal,
            carbsGoal: goals.carbsGoal,
            fatGoal: goals.fatGoal,
            onboardingComplete: true,
            theme: theme, calorieTargetCustomised: false, suggestedCalorieGoal: goals.calorieGoal,
            weightEntries: pendingWeighIn.map { [LedgerWeightEntry(day: $0.day, kg: input.weightKg, updatedAt: $0.updatedAt)] },
            weeklyWeightChangeKg: GoalValidationPolicy.storedWeeklyChangeKg(input.weeklyChangeOverride, for: input.goal)
        )
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

public enum BakerNutritionConstants {
    public static let maxImageDimension = 1024
    public static let jpegQuality = 0.7
    public static let jpegQualityFallback = 0.5
    public static let maxImageSizeBytes = 1_048_576
    public static let minCalorieGoal = EnergyGoalTerms.minimumGoal
    public static let historyDays = 7
    public static let macroProteinPercent = 0.30
    public static let macroCarbsPercent = 0.40
    public static let macroFatPercent = 0.30
    public static let caloriesPerGramProtein = 4.0
    public static let caloriesPerGramCarbs = 4.0
    public static let caloriesPerGramFat = 9.0
}

public enum NutritionGoalCalculator {
    public static func calculate(
        input: CalorieInput,
        currentYear: Int = NutritionCalendar.currentGregorianYear()
    ) -> CalorieGoals {
        let calorieGoal = terms(input: input, currentYear: currentYear).target

        return goals(calorieGoal: calorieGoal)
    }

    public static func goals(calorieGoal: Int) -> CalorieGoals {
        CalorieGoals(
            calorieGoal: calorieGoal,
            proteinGoal: roundToInt((Double(calorieGoal) * BakerNutritionConstants.macroProteinPercent) / BakerNutritionConstants.caloriesPerGramProtein),
            carbsGoal: roundToInt((Double(calorieGoal) * BakerNutritionConstants.macroCarbsPercent) / BakerNutritionConstants.caloriesPerGramCarbs),
            fatGoal: roundToInt((Double(calorieGoal) * BakerNutritionConstants.macroFatPercent) / BakerNutritionConstants.caloriesPerGramFat)
        )
    }

    /// The maintenance target (TDEE) before any goal adjustment — the anchor the
    /// safe-range band is measured against.
    public static func maintenanceTDEE(
        input: CalorieInput,
        currentYear: Int = NutritionCalendar.currentGregorianYear()
    ) -> Int {
        terms(input: input, currentYear: currentYear).maintenance
    }

    /// The daily target the goal adjustment implies *before* the minimum-goal
    /// clamp. When this dips below ``BakerNutritionConstants/minCalorieGoal`` the
    /// requested deficit is too aggressive for this body (Goal Validation warns).
    public static func unclampedTarget(
        input: CalorieInput,
        currentYear: Int = NutritionCalendar.currentGregorianYear()
    ) -> Int {
        terms(input: input, currentYear: currentYear).unclampedTarget
    }

    /// Daily calories per kilogram a week of change: the shipped goal table's
    /// −500 for a 0.5 kg loss and +300 for a 0.3 kg gain.
    public static let kcalPerWeeklyKg = 1000.0

    /// The widest daily surplus the pace scale can request: gain at its ceiling.
    public static var maxSurplus: Int {
        dailyAdjustment(weeklyChangeKg: GoalValidationPolicy.maxSustainableWeeklyGainKg)
    }

    /// The daily calorie change a weekly weight change asks for.
    public static func dailyAdjustment(weeklyChangeKg: Double) -> Int {
        Int((weeklyChangeKg * kcalPerWeeklyKg).rounded())
    }

    /// The weekly changes the calculator accepts as an override.
    static var acceptedWeeklyChangeKg: ClosedRange<Double> {
        -GoalValidationPolicy.maxSustainableWeeklyLossKg...GoalValidationPolicy.maxSustainableWeeklyGainKg
    }

    public static func terms(input: CalorieInput, currentYear: Int = NutritionCalendar.currentGregorianYear()) -> EnergyGoalTerms {
        let base = EnergyGoalTerms.storedProfile(gender: input.gender.rawValue, birthYear: input.birthYear,
                                     heightCm: input.heightCm, weightKg: input.weightKg,
                                     activity: input.activityLevel.rawValue, goal: input.goal.rawValue,
                                     year: currentYear)!
        guard let pace = input.weeklyChangeOverride, pace.isFinite, acceptedWeeklyChangeKg.contains(pace) else { return base }
        return EnergyGoalTerms(weightKg: input.weightKg, heightCm: input.heightCm, age: currentYear - input.birthYear,
                               sexOffset: base.sexOffset, activityMultiplier: base.activityMultiplier,
                               adjustment: dailyAdjustment(weeklyChangeKg: pace))
    }

    private static func roundToInt(_ value: Double) -> Int {
        Int(value.rounded(.toNearestOrAwayFromZero))
    }
}
