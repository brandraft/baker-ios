import XCTest
@testable import BakerCore

final class ScanProgressAndGoalAnchorTests: XCTestCase {
    // MARK: - Calculator anchor

    private func input(
        gender: Gender = .male,
        birthYear: Int = 1990,
        heightCm: Double = 180,
        weightKg: Double = 80,
        activity: ActivityLevel = .moderate,
        goal: Goal = .maintain
    ) -> CalorieInput {
        CalorieInput(
            gender: gender,
            birthYear: birthYear,
            heightCm: heightCm,
            weightKg: weightKg,
            activityLevel: activity,
            goal: goal
        )
    }

    func testMaintenanceTDEEMatchesCalculatorAnchor() {
        let sample = input(goal: .lose)
        let tdee = NutritionGoalCalculator.maintenanceTDEE(input: sample, currentYear: 2026)
        let goal = NutritionGoalCalculator.calculate(input: sample, currentYear: 2026).calorieGoal
        // lose = maintenance − 500 (before clamp).
        XCTAssertEqual(goal, tdee - 500)
    }

    // MARK: - Signed formatter

    func testSignedNumberUsesTrueMinusAndLatinSigns() {
        let formatter = NutritionFormatter()
        XCTAssertEqual(formatter.signedNumber(-0.5), "\u{2212}0.5")
        XCTAssertEqual(formatter.signedNumber(0.3), "+0.3")
        XCTAssertEqual(formatter.signedNumber(0), "0")
    }

    // MARK: - Scan processing stage mapping (spec 2b)

    func testStageProgressFloorsMatchSpec() {
        XCTAssertEqual(ScanProcessingStage.uploaded.progress, 0.30, accuracy: 0.0001)
        XCTAssertEqual(ScanProcessingStage.providerResponded.progress, 0.75, accuracy: 0.0001)
        XCTAssertEqual(ScanProcessingStage.resolved.progress, 1.0, accuracy: 0.0001)
    }

    func testCreepNeverExceedsFivePercentBeyondStageFloor() {
        let clamped = ScanProcessingProgressPolicy.clampedProgress(
            stage: .uploaded,
            proposed: 0.99,
            previous: 0.30
        )
        XCTAssertEqual(clamped, 0.35, accuracy: 0.0001) // 0.30 + 0.05 cap
    }

    func testProgressNeverRegresses() {
        let clamped = ScanProcessingProgressPolicy.clampedProgress(
            stage: .uploaded,
            proposed: 0.10,
            previous: 0.33
        )
        XCTAssertEqual(clamped, 0.33, accuracy: 0.0001)
    }

    func testResolvedStageSnapsToFull() {
        let clamped = ScanProcessingProgressPolicy.clampedProgress(
            stage: .resolved,
            proposed: 1.0,
            previous: 0.78
        )
        XCTAssertEqual(clamped, 1.0, accuracy: 0.0001)
    }

    func testCaptionKeysAdvanceWithStages() {
        XCTAssertEqual(ScanProcessingStage.uploading.captionKey, "scan.stageIdentify")
        XCTAssertEqual(ScanProcessingStage.providerResponded.captionKey, "scan.stagePortion")
        XCTAssertEqual(ScanProcessingStage.resolved.captionKey, "scan.stageCompute")
    }
}
