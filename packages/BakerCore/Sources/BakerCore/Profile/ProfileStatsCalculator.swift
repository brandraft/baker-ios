import Foundation

public struct MacroProgress: Equatable, Sendable {
    public var consumed: Double
    public var goal: Double
    public var remaining: Double
    public var progress: Double

    public init(consumed: Double, goal: Double) {
        self.consumed = max(consumed, 0)
        self.goal = max(goal, 0)
        remaining = max(self.goal - self.consumed, 0)
        progress = Self.progress(consumed: self.consumed, goal: self.goal)
    }

    private static func progress(consumed: Double, goal: Double) -> Double {
        guard goal > 0 else { return 0 }
        return min(max(consumed / goal, 0), 1)
    }
}

public struct DashboardSummary: Equatable, Sendable {
    public var calorieGoal: Double
    public var consumedCalories: Double
    public var remainingCalories: Double
    public var calorieProgress: Double
    public var protein: MacroProgress
    public var carbs: MacroProgress
    public var fat: MacroProgress
    public var scanCount: Int
    public var mealCount: Int

    public init(profile: Profile, todayLog: DailyLog, meals: [Meal]) {
        // D1: no reference target (setup skipped or unfinished) reads as no goal: nothing remaining, no progress.
        calorieGoal = profile.hasReferenceTarget ? max(Double(profile.calorieGoal), 0) : 0
        consumedCalories = max(todayLog.totals.calories, 0)
        remainingCalories = max(calorieGoal - consumedCalories, 0)
        calorieProgress = MacroProgress(consumed: consumedCalories, goal: calorieGoal).progress
        protein = MacroProgress(consumed: todayLog.totals.protein, goal: Double(profile.proteinGoal))
        carbs = MacroProgress(consumed: todayLog.totals.carbs, goal: Double(profile.carbsGoal))
        fat = MacroProgress(consumed: todayLog.totals.fat, goal: Double(profile.fatGoal))
        scanCount = max(todayLog.scanCount, 0)
        mealCount = meals.count
    }
}

public enum DailySurfaceContentPresenter {
    public static let historyDayCount = 7

    public static func dashboardSummary(
        profile: Profile,
        todayLog: DailyLog,
        meals: [Meal]
    ) -> DashboardSummary {
        DashboardSummary(profile: profile, todayLog: todayLog, meals: meals)
    }
}
