import XCTest
@testable import BakerCore

final class NutritionGoalCalculatorTests: XCTestCase {
    func testQuickAddKeypadAndEnergy() {
        XCTAssertEqual(ManualNutritionInput.quickEnergy(calories: 0, protein: 2.5, carbs: 1, fat: 1), 23)
        XCTAssertEqual(ManualNutritionInput.quickEnergy(calories: 100, protein: 2.5, carbs: 1, fat: 1), 100)
        XCTAssertNil(ManualNutritionInput.keypadText("", pressing: "⌫", decimal: true, limit: 180))
        XCTAssertEqual(ManualNutritionInput.keypadText("", pressing: ".", decimal: true, limit: 180), "0.")
        XCTAssertNil(ManualNutritionInput.keypadText("1", pressing: ".", decimal: false, limit: 2500))
        XCTAssertNil(ManualNutritionInput.keypadText("1.2", pressing: "3", decimal: true, limit: 180))
        XCTAssertNil(ManualNutritionInput.keypadText("180", pressing: "1", decimal: true, limit: 180))
        XCTAssertEqual(ManualNutritionInput.keypadText("0.5", pressing: "⌫", decimal: true, limit: 180), "0.")
    }

    func testGoalCalculationMatchesNutritionContract() {
        let goals = NutritionGoalCalculator.calculate(
            input: CalorieInput(
                gender: .male,
                birthYear: 1990,
                heightCm: 180,
                weightKg: 80,
                activityLevel: .moderate,
                goal: .maintain
            ),
            currentYear: 2026
        )

        XCTAssertEqual(goals, CalorieGoals(
            calorieGoal: 2713,
            proteinGoal: 203,
            carbsGoal: 271,
            fatGoal: 90
        ))
    }

    func testCalorieGoalDoesNotDropBelowMinimum() {
        let goals = NutritionGoalCalculator.calculate(
            input: CalorieInput(
                gender: .female,
                birthYear: 2006,
                heightCm: 150,
                weightKg: 45,
                activityLevel: .sedentary,
                goal: .lose
            ),
            currentYear: 2026
        )

        XCTAssertEqual(goals.calorieGoal, BakerNutritionConstants.minCalorieGoal)
        XCTAssertEqual(goals.proteinGoal, 90)
        XCTAssertEqual(goals.carbsGoal, 120)
        XCTAssertEqual(goals.fatGoal, 40)
    }

    func testNutritionYearUsesGregorianCalendarIndependentOfLocaleCalendar() throws {
        let fixedDate = try XCTUnwrap(DateComponents(
            calendar: Calendar(identifier: .gregorian),
            year: 2026,
            month: 6,
            day: 30
        ).date)
        let islamicCalendar = Calendar(identifier: .islamicUmmAlQura)

        XCTAssertEqual(NutritionCalendar.currentGregorianYear(now: fixedDate), 2026)
        XCTAssertNotEqual(islamicCalendar.component(.year, from: fixedDate), 2026)

        let goals = NutritionGoalCalculator.calculate(
            input: CalorieInput(
                gender: .male,
                birthYear: 1995,
                heightCm: 175,
                weightKg: 80,
                activityLevel: .moderate,
                goal: .lose
            ),
            currentYear: NutritionCalendar.currentGregorianYear(now: fixedDate)
        )

        XCTAssertEqual(goals, CalorieGoals(
            calorieGoal: 2203,
            proteinGoal: 165,
            carbsGoal: 220,
            fatGoal: 73
        ))
    }

    func testOnboardingDraftValidatesRequiredStepsAndBuildsGoals() {
        var draft = OnboardingDraft()

        XCTAssertFalse(draft.canAdvance(from: .gender))
        XCTAssertTrue(draft.canAdvance(from: .birthYear))
        XCTAssertFalse(draft.canAdvance(from: .body))

        draft.gender = .female
        draft.setBirthYear(2000)
        draft.setHeightCm(165)
        draft.setWeightKg(60)
        draft.activityLevel = .light
        draft.goal = .lose

        XCTAssertTrue(draft.canAdvance(from: .gender))
        XCTAssertTrue(draft.canAdvance(from: .body))
        XCTAssertTrue(draft.canAdvance(from: .summary))
        XCTAssertEqual(draft.projectedWeightKg, 56)
        XCTAssertEqual(draft.weeklyWeightChangeKg, -0.5)

        let goals = draft.calorieGoals(currentYear: 2026)
        XCTAssertEqual(goals, CalorieGoals(
            calorieGoal: 1343,
            proteinGoal: 101,
            carbsGoal: 134,
            fatGoal: 45
        ))
    }

    func testOnboardingDraftClampsNumericInputsToSupportedRanges() {
        var draft = OnboardingDraft(birthYear: 1800, heightCm: 20, weightKg: 900)

        XCTAssertEqual(draft.birthYear, 1935)
        XCTAssertEqual(draft.heightCm, 50)
        XCTAssertEqual(draft.weightKg, 500)

        draft.setBirthYear(3000)
        draft.setHeightCm(400)
        draft.setWeightKg(10)

        XCTAssertEqual(draft.birthYear, 2015)
        XCTAssertEqual(draft.heightCm, 300)
        XCTAssertEqual(draft.weightKg, 20)
    }

    func testOnboardingNumericInputParsesWesternDigits() {
        XCTAssertEqual(OnboardingNumericInput.birthYear(from: "1994"), 1994)
        XCTAssertEqual(OnboardingNumericInput.heightCm(from: "172.5"), 172.5)
        XCTAssertEqual(OnboardingNumericInput.weightKg(from: " 70.5 "), 70.5)
    }

    func testOnboardingNumericInputRejectsEmptyAndOutOfRangeValues() {
        XCTAssertNil(OnboardingNumericInput.birthYear(from: ""))
        XCTAssertEqual(OnboardingNumericInput.birthYear(from: "1935"), 1935)
        XCTAssertNil(OnboardingNumericInput.birthYear(from: "1934"))
        XCTAssertNil(OnboardingNumericInput.birthYear(from: "1994.5"))
        XCTAssertNil(OnboardingNumericInput.heightCm(from: "abc175"))
        XCTAssertNil(OnboardingNumericInput.weightKg(from: "-70"))
        XCTAssertNil(OnboardingNumericInput.heightCm(from: "49"))
        XCTAssertNil(OnboardingNumericInput.weightKg(from: "501"))
    }

    func testManualNutritionInputParsesWesternDigits() {
        XCTAssertEqual(ManualNutritionInput.calories(from: "1,240"), 1240)
        XCTAssertEqual(ManualNutritionInput.protein(from: "35.5"), 35.5)
        XCTAssertEqual(ManualNutritionInput.carbs(from: "40.25"), 40.25)
        XCTAssertEqual(ManualNutritionInput.fat(from: "15"), 15)
    }

    func testManualNutritionInputRejectsInvalidOrOutOfRangeValues() {
        XCTAssertNil(ManualNutritionInput.calories(from: ""))
        XCTAssertNil(ManualNutritionInput.calories(from: "0"))
        XCTAssertNil(ManualNutritionInput.calories(from: "2500.5"))
        XCTAssertNil(ManualNutritionInput.protein(from: ""))
        XCTAssertNil(ManualNutritionInput.protein(from: "181"))
        XCTAssertNil(ManualNutritionInput.carbs(from: ""))
        XCTAssertNil(ManualNutritionInput.carbs(from: "251"))
        XCTAssertNil(ManualNutritionInput.fat(from: ""))
        XCTAssertNil(ManualNutritionInput.fat(from: "141"))
        XCTAssertNil(ManualNutritionInput.fat(from: "abc15"))
    }

    func testCorrectionGramsParsesDigitsAndEnforcesCorrectionRange() {
        XCTAssertEqual(ManualNutritionInput.correctionGrams(from: "120"), 120)
        XCTAssertEqual(ManualNutritionInput.correctionGrams(from: "0.5"), 0.5)
        XCTAssertEqual(ManualNutritionInput.correctionGrams(from: "5000"), 5000)
        XCTAssertNil(ManualNutritionInput.correctionGrams(from: ""))
        XCTAssertNil(ManualNutritionInput.correctionGrams(from: "0"))
        XCTAssertNil(ManualNutritionInput.correctionGrams(from: "5000.5"))
    }

    func testCorrectedTotalsMatchLedgerRounding() {
        let per100g = NutritionTotals(calories: 150, protein: 3.33, carbs: 28.17, fat: 2.05)
        // 183.36 g rounds to 183.4 g before scaling, as the diary does.
        let totals = ManualNutritionInput.correctedTotals(per100g: per100g, grams: 183.36)

        XCTAssertEqual(totals.calories, 275)
        XCTAssertEqual(totals.protein, 6.1, accuracy: 0.0001)
        XCTAssertEqual(totals.carbs, 51.7, accuracy: 0.0001)
        XCTAssertEqual(totals.fat, 3.8, accuracy: 0.0001)
    }
}
