import XCTest
@testable import BakerCore

final class ProfileStatsCalculatorTests: XCTestCase {
    func testDashboardSummaryCapsProgressAndRemainingValues() {
        let profile = Profile(
            id: "user-1",
            name: "Sam",
            gender: .male,
            birthYear: 1995,
            heightCm: 178,
            weightKg: 76,
            activityLevel: .moderate,
            goal: .lose,
            calorieGoal: 1_850,
            proteinGoal: 135,
            carbsGoal: 185,
            fatGoal: 60,
            onboardingComplete: true,
            theme: .light
        )
        let meal = Meal(
            id: "meal-1",
            userId: "user-1",
            dailyLogId: "today",
            mealType: .lunch,
            name: "Chicken",
            totals: NutritionTotals(calories: 620, protein: 46, carbs: 64, fat: 18),
            portionDescription: "1 plate",
            source: .ai,
            confidence: 0.9,
            createdAt: "2026-06-27T12:00:00Z"
        )
        let summary = DailySurfaceContentPresenter.dashboardSummary(
            profile: profile,
            todayLog: DailyLog(
                id: "today",
                userId: "user-1",
                date: "2026-06-27",
                totals: NutritionTotals(calories: 2_100, protein: 70, carbs: 220, fat: 30),
                scanCount: 2
            ),
            meals: [meal]
        )

        XCTAssertEqual(summary.calorieGoal, 1_850)
        XCTAssertEqual(summary.consumedCalories, 2_100)
        XCTAssertEqual(summary.remainingCalories, 0)
        XCTAssertEqual(summary.calorieProgress, 1)
        XCTAssertEqual(summary.protein.remaining, 65)
        XCTAssertEqual(summary.carbs.progress, 1)
        XCTAssertEqual(summary.scanCount, 2)
        XCTAssertEqual(summary.mealCount, 1)
    }
}
